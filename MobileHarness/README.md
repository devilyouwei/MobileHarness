# MobileHarness Technical Design

MobileHarness connects native observations, role decisions and authorized actions in an iOS application. App composes the scoped module roots and coordinates their lifetimes.

1. [Part I — Architecture](#part-i--architecture) — Explains the biomimetic design philosophy, framework and architectural boundaries.
2. [Part II — Module Design](#part-ii--module-design) — Describes module responsibilities, interfaces and relationships.
3. [Part III — Key Workflows](#part-iii--key-workflows) — Explains the principal workflows across modules.

Detailed implementation design belongs in the owning module and nested directory READMEs. Each first-level directory links to its development guide. The [repository instructions](../AGENTS.md#1-read-and-maintain-documentation) define what to read before making changes.

## Part I — Architecture

Actions owns the installed capability tree, every Action, State and Instruction definition including the root System commands, stateless projection, rendering, call verification and the model-facing description of Action calls in two independent parts: the Shell scheduling guide and the sampled tree. Its Shell retains bounded execution state, including root leases, pending calls and terminal results. Actions retains prompt selection and paging history per registered Swift type. Agents holds a revocable handle per session and role. The System Node owns one GlobalState dictionary for all roles and sessions within each ActionsContainer. Agents credits verified uses, assembles requests, renders observations and submits calls. Both sides share `ActionCallLimits.callsPerScope`. See [Actions contracts](Actions/Support/Contracts/README.md).

### 1. Biomimetic design

MobileHarness follows a **perception–cognition–action feedback loop**: observations inform decisions, decisions lead to actions, and observed outcomes inform subsequent decisions. This design **separates understanding a goal from carrying it out**, with coordination connecting the two. **Completion and failure feed back into cognition** so subsequent decisions reflect what actually happened.

### 2. Framework

```mermaid
flowchart TB
    subgraph Host["APP"]
        App["App<br/>Construction and lifecycle"]:::host
    end
    subgraph Behavior["BEHAVIOR LOOP"]
        A["Agents<br/>Cognition and role policy"]:::agent
        G["Gateway<br/>Internal Signal transport"]:::gateway
        X["Actions<br/>Business validation and execution"]:::action
    end
    subgraph Foundations["FOUNDATIONS"]
        direction LR
        UI["UI<br/>Interaction and presentation"]:::ui
        P["PlatformKit<br/>Native I/O and observations"]:::platform
        M["ModelKit<br/>Inference and resources"]:::model
        S["Storage<br/>Files and records"]:::storage
    end
    App -.->|"owns module lifetimes"| Behavior
    App -.->|"constructs and injects"| Foundations
    A <-->|"peer role messages"| G
    A ==>|"Action, Tool and Control"| X
    X -.->|"in-process results and feedback"| A
    A -->|"selected cognitive /<br/>data capabilities"| Foundations
    X ==>|"selected execution<br/>capabilities"| Foundations
    Foundations -->|"local UI requests /<br/>native observations"| A
    classDef host fill:#eaf2ff,stroke:#5078b8,color:#203b64
    classDef agent fill:#f0eaff,stroke:#8261b5,color:#463065
    classDef gateway fill:#fff2d9,stroke:#bf842c,color:#694511
    classDef action fill:#ffecef,stroke:#b86178,color:#6b2b3d
    classDef ui fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    classDef platform fill:#eaf7ed,stroke:#56936a,color:#2c573a
    classDef model fill:#eeefff,stroke:#747bb8,color:#3c426d
    classDef storage fill:#faf3e4,stroke:#a18a4e,color:#61512a
    style Host fill:#f4f7fd,stroke:#8ca7ce,color:#203b64
    style Behavior fill:#faf7fd,stroke:#b1a0c4,color:#463065
    style Foundations fill:#f5f9f8,stroke:#8ca89f,color:#34594d
    linkStyle 0,1 stroke:#738299,stroke-width:1.5px,stroke-dasharray:7 4
    linkStyle 2 stroke:#bf842c,stroke-width:2.5px
    linkStyle 3,6 stroke:#b86178,stroke-width:2.5px
    linkStyle 4 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
    linkStyle 5 stroke:#747bb8,stroke-width:1.5px
    linkStyle 7 stroke:#3985a4,stroke-width:1.5px
```

**App constructs the module roots**, connects their public interfaces through **dependency injection** and coordinates startup, foreground transitions, shutdown and replacement. **Each module owns its internal services and long-running work**; cancellation and cleanup follow that owner's lifecycle independently of individual pages.

**UI requests and native observations enter the responsible Agents directly**. **Perception roles** process audio, images and device observations; **cognitive roles** interpret intent, maintain goals and context, manage **conversation and Task scope** and coordinate specialized roles. Agents use deterministic processing or model inference to decide which operations to request. Role categories and their configuration are described in [Agents](Agents/README.md#agent-categories).

Actions publishes a host-bound directory of Apps and Nodes. Each role sets its startup selection through configuration. System exposes load, unload, set, unset, wait and bare send. Load and unload update the registered type’s selection in Actions. Set and unset commit shared values through ordinary Actions. Native reads, observations and model requests use the same reflected GlobalState. Host code can invoke any installed capability and read a State by its path.

Agents calls ActionsContainer through the direct execution interface. Actions owns Channel scheduling, resources and business validation. Scheduled calls return admission and deliver correlated start, control and terminal receipts. Direct Tool calls return their completion to the waiting caller. Gateway carries peer Agent messages and publications.

Agents and Actions use **four independent foundations** through injected capabilities: **ModelKit runs inference**, **Storage provides temporary and durable data facilities**, **PlatformKit supplies native device and operating-system access**, and **UI handles interaction and presentation**. Local rendering stays within UI; each foundation exposes reusable mechanisms that the business modules compose for a particular goal.

### 3. Principles

IoC and module containers form the framework's core design pattern. The following principles define composition, module independence and public contracts.

1. **Use IoC and module containers as the core design pattern.** Containers organize module capabilities, internal services and lifecycle. Explicit dependency injection connects modules through public interfaces. Consumers use injected capabilities without locating a global registry or reaching into another module's implementation.

2. **Let App serve as the application entry point and composition owner.** App constructs, retains and connects all module root containers, selects implementations, injects dependencies and coordinates startup, suspension, shutdown and replacement. Each module owns the construction and management of its child containers and internal services.

3. **Keep the four foundations independent.** UI, PlatformKit, ModelKit and Storage provide interface/presentation, native-platform, model-inference and storage capabilities respectively. They neither depend on other project modules nor receive one another's interfaces or containers. Where external facilities are required, App supplies adapters through ports defined by the receiving foundation, preserving its independence from the supplying module's types and implementation.

4. **Give business modules clear responsibilities and acyclic dependencies.** Agents owns cognition and decisions; Gateway owns internal Signal routing; Actions owns business execution together with its scheduling, resource and call-result Shell. App explicitly connects their public interfaces and neutral contracts. Dependency and injection directions remain clear and acyclic; results and callbacks do not introduce reverse implementation dependencies.

5. **Use containers for encapsulation and self-description.** Each container manages permissions and admission constraints, dependencies, state machines, asynchronous work and failures within its responsibility. Public contracts describe available capabilities, callable interfaces, current state, usage constraints and failure semantics. Interfaces, function catalogs, validation rules and model-visible descriptions use the owning module's authoritative declarations rather than independent definitions of the same capability. Internal implementation remains encapsulated while consumers can understand how to use and observe the module. Technical documentation describes implemented design and stays aligned with those contracts.

6. **Keep first-level modules and root containers stable.** The existing module boundaries and root-container structure are established. New capabilities belong in an existing module whose responsibilities cover them. Add a first-level module directory or module root container only when necessary, with an explicit ownership boundary, an explanation of why existing modules cannot accommodate it, a clear dependency design and user approval.

7. **Give state and work a single authoritative owner.** Each container owns the authoritative state within its responsibility; other modules read observations or submit requests through public interfaces instead of maintaining competing mutable copies. Asynchronous work belongs to an explicit owner, and module-owned work has a lifecycle independent of individual pages. Cancellation, joined cleanup and scope replacement have explicit boundaries; replacement waits for required cleanup of the previous owner.

Part II applies these principles to module boundaries and composition. Part III describes the key workflows; owning directory READMEs define internal implementation contracts.

<a id="part-ii--module-responsibilities"></a>
<a id="responsibilities-and-boundaries"></a>

## Part II — Module Design

The [Action app packages](Actions/Tree/README.md) contribute declarations and executable module factories through a build-generated index. The [UI app](Actions/Tree/UI/README.md) exposes generic Home windows, controls, capture and notices. Independent Expression and Avatar apps own business presentation; Settings owns native configuration workflows. Device adapts existing PlatformKit observations into typed read-only Nodes. Startup loading is an Agent configuration decision. Each loaded node contributes its local Actions, States, workflow Instructions and direct child summaries to the Actions directory prompt. UI owns native rendering and input. Actions binds instance functions and shared read-only State. Its consumer context contains canonical tree Markdown and a separate collection of described raw media; Agent/provider adapters own request encoding.

### 1. Directory ownership and logical modules

A first-level source directory identifies an architectural owner. A logical module identifies a responsibility and dependency boundary. A compiled target is a build unit: one architectural module may contain several targets without becoming several peer modules. Shared contracts can compile separately from the business implementation in their owning directory. AgentCore resides under Agents/Support/Core; FunctionContracts, ExecutionRuntime and CallRuntime reside under Actions/Support. Source consolidation does not change these compilation boundaries; their current file maps belong in the owning [Agents Support](Agents/Support/README.md) and [Actions Support](Actions/Support/README.md) documents.

<a id="target-map"></a>

```text
MobileHarness/
├── App/           # Lifecycle host and application composition
├── Agents/        # Cognition and role coordination with role-owned resource packages
├── Gateway/       # Internal Signal communication and admission
├── Actions/       # System and its child Apps under Tree/, shared execution and composition
├── UI/            # Independent interaction and presentation capability
├── PlatformKit/   # Independent native and device capability
├── ModelKit/      # Independent inference and model-resource capability
├── Storage/       # Independent file and database capability
└── Resources/     # App-level assets and privacy declarations
```

| Logical group                         | Owning directory                     | Module responsibility                                                                                                            | Direct relationships                                                                                                                                                       |
| ------------------------------------- | ------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Lifecycle host                        | [App](App/README.md)                 | Construct scoped roots, connect public interfaces and coordinate application lifetime.                                           | Receives OS lifecycle events; assembles module roots and invokes their public lifecycle interfaces.                                                                        |
| Cognition                             | [Agents](Agents/README.md)           | Interpret inputs, own goals and private context, select behavior and coordinate roles.                                           | Consumes required foundation capabilities; submits messages and output to Gateway; receives read-only catalog metadata and App-bound host ports through neutral contracts. |
| Internal Signal communication         | [Gateway](Gateway/README.md)         | Own the in-memory Signal channel registry, endpoint bindings and bounded delivery. | Routes addressed sends, typed requests and Pub/Sub events using registered endpoints. |
| Business execution                    | [Actions](Actions/README.md)         | Implement callable domain operations, validate execution preconditions and report actual outcomes.                               | Receives authorized invocations; uses required foundation capabilities and explicit domain ports.                                                                          |
| Foundation                            | [UI](UI/README.md)                   | Own typed interaction requests, presentation state, rendering and display receipts.                                              | Exposes public request sources and presentation capabilities to injected consumers.                                                                                        |
| Foundation                            | [PlatformKit](PlatformKit/README.md) | Own native I/O, platform permissions, device transport and native observations.                                                  | Exposes native operations and factual observations through its own interfaces.                                                                                             |
| Foundation                            | [ModelKit](ModelKit/README.md)       | Own inference, provider integration and model/artifact lifecycle.                                                                | Exposes typed model capabilities and SDK-owned integration ports.                                                                                                          |
| Foundation                            | [Storage](Storage/README.md)         | Own bounded temporary data, controlled files and durable domain repositories.                                                    | Exposes storage contracts and commit results without interpreting application policy.                                                                                      |
| Packaged definitions                  | [Resources](Resources/README.md)     | Own App-level assets and privacy declarations; modules own their packaged resources.                                          | Build tooling packages declarations; owning runtime modules validate and interpret them.                                                                                   |

Resources holds only App-level assets and privacy declarations. Each module owns the static resources it reads and packages them through its own SwiftPM target: [Agent packages](Agents/README.md#role-configuration) (role-owned configuration and prompts) and [Action resources](Actions/Tree/README.md#static-resources) (app-owned translation packaging). Shared opt-in development model artifacts are owned by repository [Models](../Models/README.md), grouped by model and consumed explicitly by tests and experiments; production resource deployment stays with Resources and ModelKit. At repository level, [Package.swift](../Package.swift) and the Xcode project define build units; `Config/`, `Tests/`, `experiments/` and `scripts/` own build configuration, application and SDK regression/acceptance coverage, case/prompt evaluations and performance experiments, and developer checks respectively. [docs](../docs/README.md) owns requirements and evidence. Internal directory maps remain in the linked READMEs.

### Limit definitions

The owning READMEs link to the source definitions for framework and root capacities.

| Module | Definition index |
| --- | --- |
| Gateway | [Transport limits and defaults](Gateway/README.md#limits-and-defaults) |
| Actions | [Root, function contract and Shell limits](Actions/README.md#limits-and-defaults) |
| Agents | [AgentCore context capacities](Agents/Support/Core/Runtime/README.md#context-and-transactions) |
| PlatformKit | [Native snapshot and broadcast limits](PlatformKit/Core/README.md#resident-state-collection-and-native-sampling) |
| UI | [Shared request capacities](UI/Shared/README.md#direct-container-contract) |
| Storage | [Document storage default](Storage/Files/README.md#responsibilities-and-interfaces) |

### 2. Dependency model

```mermaid
flowchart TB
    subgraph Host["APP"]
        App["App · Composition"]
    end
    subgraph Business["BUSINESS"]
        A["Agents · Cognition"] -->|Gateway API| G["Gateway · Signal channel"]
        A -->|ActionsContainer API| X["Actions · Business execution"]
    end
    subgraph Cognitive["AGENTCORE"]
        AC["AgentCore"]
    end
    subgraph Neutral["FUNCTION CONTRACTS"]
        FC["FunctionContracts"]
    end
    subgraph Mechanisms["ACTIONS SUPPORT"]
        CR["CallRuntime"] --> ER["ExecutionRuntime"]
    end
    subgraph Foundations["FOUNDATIONS"]
        UI["UI"]
        P["PlatformKit"]
        M["ModelKit"]
        S["Storage"]
    end
    App --> A
    App --> G
    App --> X
    App --> Foundations
    A --> AC
    A -.-> FC
    AC -.-> FC
    X -.-> FC
    X --> CR
    X --> ER
    CR -.-> FC
    ER -.-> FC
    A -->|public capabilities| Foundations
    X -->|public capabilities| Foundations
    classDef host fill:#eaf2ff,stroke:#5078b8,color:#203b64
    classDef agent fill:#f0eaff,stroke:#8261b5,color:#463065
    classDef gateway fill:#fff2d9,stroke:#bf842c,color:#694511
    classDef action fill:#ffecef,stroke:#b86178,color:#6b2b3d
    classDef neutral fill:#f4f5f8,stroke:#939bad,color:#414b60
    classDef ui fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    classDef platform fill:#eaf7ed,stroke:#56936a,color:#2c573a
    classDef model fill:#eeefff,stroke:#747bb8,color:#3c426d
    classDef storage fill:#faf3e4,stroke:#a18a4e,color:#61512a
    class App host
    class A,AC agent
    class G gateway
    class X,CR,ER action
    class FC neutral
    class UI ui
    class P platform
    class M model
    class S storage
    style Host fill:#f4f7fd,stroke:#8ca7ce
    style Business fill:#faf7fd,stroke:#b1a0c4
    style Cognitive fill:#faf7fd,stroke:#b1a0c4
    style Neutral fill:#f4f5f8,stroke:#939bad
    style Mechanisms fill:#fff5f6,stroke:#b86178
    style Foundations fill:#f5f9f8,stroke:#8ca89f
```

<a id="ownership-and-compilation"></a>
<a id="compilation-dependencies"></a>

The diagram summarizes permitted dependency directions between logical groups. It does not enumerate every target or require every possible dependency.

Every arrow in this figure means **compile-time dependency**. Dashed arrows identify neutral contract imports. App injects the ActionsContainer into Agents and supplies Gateway ports for peer communication. Agents binds feedback and consumes the Actions execution contract and model context. FunctionContracts remains independently compiled.

System frameworks and approved third-party libraries are external dependencies and are omitted from the graph for readability. Dependencies between targets inside one foundation remain internal to that foundation and must be acyclic. In the current target graph, UI has no package-target dependencies and uses Apple presentation frameworks; PlatformKit has no package-target dependencies; ModelKit and Storage each contain multiple targets within their own SDK boundary. [Package.swift](../Package.swift) defines those exact build units.

**Foundation isolation is mandatory.** UI, PlatformKit, ModelKit and Storage must not import one another or any other project module. Their external dependencies are limited to system frameworks and approved third-party libraries. Targets within the same foundation may depend on that foundation's own contracts and mechanisms. A foundation that needs an external facility defines a neutral port in its own API; an upper-layer adapter supplies the implementation. Injecting an adapter must not introduce foreign project types or a hidden business dependency into the foundation's contract.

**Business dependencies are directional.** Agents consumes the injected ActionsContainer and neutral function contracts directly. Its peer adapters import Gateway public Signal interfaces. Actions must not import Agents, Gateway orchestration or App. Gateway must not import concrete Agent roles, Actions business implementations, App or foundational implementations. FunctionContracts defines the neutral execution boundary for Agents, Actions and App. Gateway compiles independently. No module may reach through another module's public interface into private implementation.

**Shared targets remain neutral.** FunctionContracts is a leaf target without project dependencies. It compiles execution contracts from Actions/Support/Contracts and the public Node contracts listed in Package.swift from their owning Actions/Tree directories. AgentCore depends only on FunctionContracts and owns cognitive identity, communication, Task and decision contracts; ExecutionRuntime and CallRuntime own reusable execution and call mechanisms. Their physical placement under Agents or Actions does not authorize a dependency on those directories' business implementations. ExecutionRuntime depends on FunctionContracts; CallRuntime depends on FunctionContracts and ExecutionRuntime. These targets must not accumulate role policy, device logic or application composition. AppLifecycle is another independent target under App; it implements the generic lifecycle graph without importing business modules.

<a id="ioc-and-container-ownership"></a>

#### IoC, composition and container ownership

Inversion of Control (IoC) separates dependency assembly from capability use. App constructs and retains all seven module roots and connects their public capabilities through initializers, configuration interfaces and callbacks. The foundation isolation and directional business dependencies defined above govern injection as well as imports. Each module owns its state and internal work; only App resolves application registrations.

**ApplicationContainer is the application composition registry.** It uses FactoryKit instance-local registration and caching to retain module roots within one application scope. ServiceFactories resolves those roots and connects their public capabilities; ModuleRegistration supplies the lifecycle graph. Cached construction and asynchronous startup are separate operations: resolving a root does not make its capabilities ready. Replacement waits for the previous scope's required cleanup.

**Module containers are capability and lifecycle owners.** They expose related capabilities and retain their internal services. They are not additional FactoryKit registries. Child containers belong to their module root; App's convenience factories project those existing instances rather than constructing independent copies.

| App-owned module root | Containerized capabilities within the root                                                                                                              |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- |
| AgentContainer        | Assistant, ApplicationControl, Writer, Memory, SpeechPerception and VisionPerception                             |
| GatewayContainer      | In-memory channel definitions, endpoint grants, typed request handlers, event subscriptions and bounded delivery                                                                   |
| ActionsContainer      | Function catalogs, validation and execution services; business domains and individual functions remain library declarations without separate containers |
| UIContainer           | Home, Camera, Settings, ModelResources, Navigation, Album, History, Devices, Diagnostics, Window, Web, Island and RuntimeLog                                                  |
| PlatformContainer     | AudioContainer, VisionContainer and ConnectivityContainer                                                                                               |
| ModelContainer        | ModelLanguageContainer, ModelSpeechContainer, ModelVisionContainer and ModelArtifactsContainer                                                          |
| StorageContainer      | FilesContainer and the injected DatabaseStorage backend interface                                                                       |

Agents separates root host/execution contracts from Support adapters and role-owned orchestration. App binds those public contracts; the [Agents design](Agents/README.md#root-source-ownership) owns internal source placement and catalog assembly.

The table describes ownership; module READMEs define child interfaces and internal lifecycle. ContainerFailureChannel, executionBindings and ForegroundPreparation are supporting lifecycle services, not additional module roots.

Settings commits invalidate the affected model resources through App composition. The foreground home worker checks the current ModelKit handles, loads missing resources, and sends the active local model name to ApplicationControl for the expanded Island. Errors and transient notifications share the root’s bottom Toast. See [App composition](App/Composition/README.md).

The following diagram focuses on the three business roots and their injected runtime ports. Foundation capability use appears in Part I; startup dependencies appear in Part III. These arrows do not represent Swift imports.

```mermaid
flowchart TB
    APP["App<br/>Composition · Lifecycle"]

    subgraph ROOTS["APP-SCOPED ROOTS"]
        direction LR
        subgraph COG["AGENTS"]
            A["AgentContainer<br/>Roles · Mounts · Tasks"]
        end
        subgraph COORD["GATEWAY"]
            G["GatewayContainer<br/>Signals · Admission"]
        end
        subgraph EXEC["ACTIONS"]
            X["ActionsContainer<br/>Catalog · Validation · Execution"]
            LIB["Composable library<br/>Domains · Modules · Actions"]
            X -->|assemble / invoke| LIB
        end
    end

    APP -.->|construct / start / stop| A
    APP -.->|construct / start / stop| G
    APP -.->|construct / start / stop| X
    A <-->|peer requests and events| G
    A ==>|direct calls and context| X
    X -.->|execution feedback| A

    classDef app fill:#eaf2ff,stroke:#5078b8,color:#203b64
    classDef agent fill:#f0eaff,stroke:#8261b5,color:#463065
    classDef gateway fill:#fff2d9,stroke:#bf842c,color:#694511
    classDef actions fill:#ffecef,stroke:#b86178,color:#6b2b3d
    class APP app
    class A agent
    class G gateway
    class X,LIB actions
    linkStyle 0 stroke:#b86178,stroke-width:1.5px
    linkStyle 1,2,3 stroke:#738299,stroke-width:1.5px,stroke-dasharray:7 4
    linkStyle 4 stroke:#bf842c,stroke-width:2px
    linkStyle 5 stroke:#b86178,stroke-width:3px
    linkStyle 6 stroke:#438463,stroke-width:1.7px,stroke-dasharray:2 3
    style ROOTS fill:#f8fafc,stroke:#939bad,color:#414b60
    style COG fill:#f0eaff,stroke:#8261b5,color:#463065
    style COORD fill:#fff2d9,stroke:#bf842c,color:#694511
    style EXEC fill:#ffecef,stroke:#b86178,color:#6b2b3d
```

App manages lifecycle and supplies the existing roots. Agents uses ActionsContainer for direct calls and binds in-process receipts to the original caller. Gateway registers peer endpoints and delivers role messages.

### 3. Ownership at runtime

| Concern | Authority |
| --- | --- |
| Scope and assembly | App creates the roots, injects their interfaces and joins shutdown or replacement. |
| Goal, context and permission | The owning Agent admits the request under its current policy and freezes the effective Actions or Tool catalog for inference. |
| Coordination | Gateway validates endpoint identity and envelope metadata and owns Signal delivery and routing. Actions owns execution scope, scheduling, resource arbitration and result retention. |
| Business effects | Actions resolves the canonical handler, validates business conditions and returns actual completion or failure. |
| Native and durable facts | UI owns presentation, PlatformKit owns platform and device facts, ModelKit owns inference, and Storage owns commit and recovery evidence. |
| Packaged declarations | Agents packages role descriptors and prompts. Actions owns capability declarations and their localized documentation. Resources owns App-level assets. |

The individual module designs above identify their public interfaces, direct relationships and internal data flow.

<a id="part-iii--cross-module-technical-design"></a>

<a id="cross-module-flows"></a>

## Part III — Key Workflows

The App persists the application language and supplies the same resolved preference to UI presentation, Agent request assembly and Apple speech selection. UI owns string lookup, Agents owns prompt selection, and ModelKit owns individual recognition sessions. The preference travels through existing composition ports without changing the Gateway or persisted conversation protocol.

| Workflow family | Entry points |
| --- | --- |
| Root scope and observation | [Startup and lifecycle](#1-containerization-dependencies-startup-and-lifecycle) · [State reads](#6-state-ownership-state-machines-and-model-observations) · [Diagnostics](#20-diagnostics-ui-presentation-and-native-rendering) · [Cancellation and completion](#21-cross-module-cancellation-pressure-and-completion) |
| Input and cognition | [Signals and delegation](#2-signals-and-agent-communication) · [UI requests](#3-ui-requests-and-shared-business-execution) · [Navigation](#4-page-navigation-and-visible-page-context) · [Actions context and model requests](#5-actions-context-and-model-requests) · [Assistant full duplex](#assistant-full-duplex-interaction) |
| Execution and feedback | [Capability resolution](#7-capability-declaration-resolution-and-execution-routes) · [Function Tokens](#8-function-token-and-action-call-protocol) · [Channel and wait](#9-channel-ordering-wait-and-resource-ownership) · [ReACT feedback](#10-react-continuation-and-execution-feedback-causality) |
| Native interactions | [Listening and ASR](#11-listening-asr-and-sound-source-observations) · [Speech playback](#12-reply-synthesis-playback-and-listening-restoration) · [Vision and tracking](#13-camera-preview-vision-and-tracking) · [Photo, video and album](#14-photovideo-capture-app-album-and-system-export) · [Robot motion](#15-robot-motion-hardware-facts-and-control-handoff) · [Bluetooth](#16-bluetooth-discovery-connection-and-recovery) |
| Durable data and models | [Provider and model resources](#17-settings-provider-and-model-resource-workflows) · [History and restart](#18-history-business-records-and-restart-behavior) · [Inference](#19-model-lifecycle-and-inference-boundaries) |

### 1. Containerization, dependencies, startup and lifecycle

#### Container ownership

App's ApplicationContainer retains one instance of each module root per application scope: StorageContainer, ModelContainer, PlatformContainer, UIContainer, ActionsContainer, GatewayContainer and AgentContainer. Each root owns its child containers, state, workers and resource cleanup. ServiceFactories injects public capabilities; ModuleRegistration declares lifecycle dependencies. Container construction and asynchronous startup are separate phases.

#### Dependencies and startup

Arrows point from a prerequisite to the service that waits for it, matching [ModuleRegistration](App/Composition/ModuleRegistration.swift). App owns diagnostics, execution bindings and home preparation. The four foundation roots each depend on diagnostics; ModelKit owns its model files and downloads independently of Storage.

```mermaid
flowchart TB
    D["diagnostics"]
    subgraph F["Independent foundations"]
        S["StorageContainer"]
        M["ModelContainer"]
        P["PlatformContainer"]
        U["UIContainer"]
    end
    D --> S
    D --> M
    D --> P
    D --> U
    S --> B["executionBindings"]
    M --> B
    M --> MP["memoryPressure"]
    P --> MP
    P --> B
    U --> B
    B --> X["ActionsContainer"]
    X --> G["GatewayContainer"]
    G --> A["AgentContainer"]
    A --> H["homePreparation"]
    style F fill:#f4f8f5,stroke:#56936a,color:#2c573a
    classDef host fill:#eaf2ff,stroke:#5078b8,color:#203b64
    classDef foundation fill:#eaf7ed,stroke:#56936a,color:#2c573a
    classDef business fill:#f0eaff,stroke:#8261b5,color:#463065
    class D,B,H,MP host
    class S,M,P,U foundation
    class X,G,A business
```

[ApplicationLifecycle](App/Lifecycle/ApplicationLifecycle.swift) selects the first registered service whose prerequisites are ready and starts services serially. With the current registration order, startup is: **diagnostics → storage → model → platform → memoryPressure → ui → executionBindings → actions → gateway → agents → homePreparation**. This sequence reflects the current registration order; the readiness prerequisites are the edges above. Storage opens repositories; ModelKit prepares its own artifact management and registers inference capabilities, with weights loaded on demand. executionBindings waits for all four foundation roots before assembling the business execution interfaces.

During `executionBindings`, App supplies shared history, failure reporting, deferred maintenance and title services, and controller policy. Actions installs the catalog and execution Shell. Actions starts with no Agent runtime or interaction ID. Gateway configures and starts its transport next. The Agents startup step then validates role coverage against the live catalog, allocates an interaction ID and binds execution feedback and peer endpoints. Home preparation follows the foreground and visible-home checks.

Home foreground preparation includes the selected local Decision route alongside the existing conversation/speech and optional vision capabilities. Agents supplies saved selection, App connects the generic preparation worker, and ModelKit checks/warms the resource. An absent local selection performs no load; preparation failures remain visible before home reports ready. Optional installed speech enhancement is also prepared through ModelKit, independently of the listening denoising switch. The ModelKit root independently warms installed Zipformer while foregrounded, without making it a Home readiness requirement. See [foreground preparation](App/Composition/README.md).

#### Lifecycle

| Transition                     | Cross-module contract                                                                                                                                                                                                                                                                                    |
| ------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Initial startup                | Wait for an active Scene; validate the static dependency graph before starting services.                                                                                                                                                                                                                 |
| Scene hidden / restored        | Retain model, platform, UI, Actions, Gateway and Agents roots. Owners stop camera/tracking and foreground device work, detach local rendering, and restore visible capabilities on activation. Voice, inference and admitted business work retain their owners under OS execution and permission limits. |
| Startup failure / interruption | Invalidate admission, cancel startup, clean the partially started service, then stop started services in reverse order. Preserve primary and cleanup failures.                                                                                                                                           |
| Root stop / replacement        | Invalidate admission, cancel and join startup/scene workers, then stop services in reverse order. Each root joins its owned work; cleanup must complete before scope replacement.                                                                                                                        |

Shutdown runs **homePreparation → agents → gateway → actions → executionBindings → ui → memoryPressure → platform → model → storage → diagnostics**. Execution bindings and cleanup ports remain available until Agents, Gateway and Actions finish draining. Repeated stop requests join the same shutdown; failed cleanup retains the scope and blocks replacement. Reactivation does not replay device effects.

[Container ownership](#ioc-and-container-ownership) · [Composition](App/Composition/README.md) · [Lifecycle](App/Lifecycle/README.md)

### 2. Signals and Agent communication

<a id="native-input-and-internal-signals"></a>
<a id="2-input-signal-and-agent-communication"></a>

#### Signal sources and internal paths

External Signal uses module-owned SignalListener subtypes. Internal Signals carry Agent-to-Agent requests, replies and events. Agents invoke Actions and receive execution feedback in process. Cross-process IPC has no runtime transport in this design.

1. **External Signal — world and screen IO.** PlatformKit supplies device IO such as microphone PCM, camera frames and device observations. UI supplies screen IO such as clicks, gestures, text and form submissions. The responsible Agent directly consumes injected observation/request ports and owns the subscription, adaptation and freshness checks. Perception roles interpret sensory data; typed screen input enters its responsible role directly. Capability-owner observations use the same local input path. Capture activation and native cleanup remain Actions/PlatformKit responsibilities. Facts that need no cognition skip Agents: App composition consumes the PlatformKit memory-warning listener and calls the ModelKit release entry.

2. **Internal Signal — Agent-to-Agent communication.** An Agent sends typed requests to a peer or publishes events, including perception results and task facts. Agents binds identity, schema and execution authority. Consumers explicitly own event subscriptions; publishers do not discover consumers or wait for readiness. Gateway routes direct requests and filters existing event branches by channel, source and scope/session. The receiving Agent owns interpretation, acknowledgment and subsequent processing.

**Role channel declarations.** Each role package’s `Agent.json` maps peer protocol IDs to channel names and transport kinds. Startup binds each role endpoint to these routes and rejects missing required declarations. [Role configuration](Agents/README.md#channels)

Gateway keeps up to 256 channel definitions in memory until shutdown. A definition records the name and transport kind (`send` or `pubSub`). Registering the same name and kind reuses the definition. A conflicting kind fails. App can define additional system channels through `signals.registerChannel(_:kind:)`. Access still depends on the endpoint’s own bindings. [Gateway transport](Gateway/Input/SignalTransport.swift)

```mermaid
flowchart LR
    P["PlatformKit, UI and capability owners"] -->|"local observation or request"| A["Agent instance"]
    Peer["Peer Agent"] -->|"typed request or publication"| G["Gateway"]
    G -->|"addressed request or matching subscription"| A

    G -->|"addressed task fact"| A
    A -->|"Action / Tool / Control"| X["ActionsContainer"]
    X -.->|"Tool result or scheduled execution feedback"| A
```

The diagram shows the peer transport and the direct Actions execution boundary. The role decides whether a received result completes a waiting call, updates local state or enters model context. The [execution sequence](#action-lifecycle-responsibilities) shows the call and its feedback.

Writer sends its admission decision through the addressed request and publishes subsequent task reports through its own Gateway endpoint.

#### Delivery and lifecycle

- **Identity and authorization.** Direct inputs retain their source/session/generation. Internal Signals bind the actual producer/incarnation and communication contract; Gateway checks endpoint tokens, envelope version, size, hops, deadline and capacity. Execution Feedback retains the original endpoint and call identity. Retired identities cannot target replacement roles.
- **Admission and completion.** An addressed send completes when the receiver’s handler returns. A typed peer request returns the receiver’s reply to the waiting caller. A publication confirms local admission and can succeed without subscribers. Gateway delivers matching events in order per channel and subscriber, with independent branches for other channels or subscribers. The business owner reports actual completion separately. Processing context carries causality; execution permissions remain owner-bound.
- **Capacity and cleanup.** Native buffers, Agent input queues and Gateway delivery retain owner-defined bounds and overflow policies. Cancellation and endpoint retirement join affected deliveries; root shutdown closes admission and joins owned work. Business owners define deduplication policies; Agent pub/sub publishes once without redelivery.

[Agents communication](Agents/Support/Core/Communication/README.md) · [Signal transport](Gateway/Input/README.md) · [Speech intake](#11-listening-asr-and-sound-source-observations) · [Vision intake](#13-camera-preview-vision-and-tracking)

#### Assistant delegation to other Agents

<a id="assistant-agent-delegation"></a>

A sender uses the root send Action. The recipient admits new work, amendments and cancellation. Writer uses send for questions and verified reports. Its next empty tool turn after a question yields until a follow-up arrives. The successful retirement signal closes tracking without a second announcement.

Each agent records only work it undertakes. The shared [AgentTask node](Actions/Tree/AgentTask/README.md) uses the Actions container’s owner credential. An active task stays visible in its owner’s AgentTask.list until its owner finishes, cancels with a reason or runtime code records failure. Turn failure and listening shutdown preserve the Assistant task. Before rotating history, ApplicationControl asks Assistant to cancel its current task through a typed Node call. Writer continues independently. A peer requests a stop via send. The recipient controls cleanup. Each agent retains its own role policy, prompt selection and root Channel.

```mermaid
sequenceDiagram
    participant A as Assistant
    participant G as Gateway
    participant S as Storage
    participant T as Actions AgentTask
    participant W as Writer
    participant M as Agents / AgentManager
    A->>G: At startup, statically subscribe to Writer task channel
    A->>A: Track producer / peer scope ID / session / origin dialog in memory
    A->>S: Persist addressed message and originating dialog
    A->>G: Send agent.task.v1 on agent.request
    G->>W: Authenticate request and decide admission
    alt New assignment
        W->>M: Obtain execution grant for the original message ID
        W->>S: Record assignment
        W->>W: Launch background worker
        W-->>G: Accepted with delegation ID
    else Update or stop
        W->>W: Apply input or begin cancellation
        W-->>G: Affected delegation and decision
    else Decline message
        W-->>G: Admission error
    end
    G-->>A: Return decision or error to waiting sender
    W->>W: Manage the catalog and select a workspace if needed
    opt Editing requested
        W->>T: AgentTask.update before editing the selected workspace
        T->>S: Commit task and receive the active record
    end
    opt Clarification
        W->>G: send question to requester
        G-->>A: Deliver scoped message
        A->>G: send user reply
        G-->>W: Resume with reply
        opt Active editing task
            W->>T: AgentTask.update once for the pending requester inputs
            W->>W: Resume editing with the updated AgentTask.list
        end
    end
    alt Management only
        W->>G: send report and return without a task
    else Work completed
        W->>W: Verify and explicitly publish or save changes
        W->>G: send report
        G-->>A: Deliver scoped message
        W->>T: AgentTask.finish with summary
    else Model abandons active work
        W->>T: AgentTask.cancel with reason
    else Requester stops active work
        W->>W: Revoke and settle outstanding operations
        W->>S: Record cancellation or cleanup failure
    end
    W->>M: Retire execution grant after cleanup
    W->>S: Record retirement
```

The send receipt acknowledges admission. A runtime failure can end active work with a reason. Failed or rejected calls remain observable to the caller.

Fixed-task executors implement `agent.task.v1` with submit/update/answer/status/cancel and role-owned typed bodies. Their progress and terminal reports share the `agent.task.events.v1` contract and are distinguished by the signal kind. The Agents output adapter validates the execution grant and coordinates outstanding Gateway work before terminal delivery. Local publication admission retires the fixed-task grant; it does not await consumer acknowledgment.

[Assistant delegation](Agents/Assistant/README.md#delegation-and-peer-facts) · [Agent controls](Agents/Support/Core/Capability/README.md#agent-controls) · [Task message values](Agents/Support/Communication/README.md) · [Independent output consumers](Agents/Support/README.md#lifetime-capacity-and-failures)

### 3. UI requests and shared business execution

```mermaid
sequenceDiagram
    box rgb(231,246,252) UI · Interaction
        participant UI as Typed request source
    end
    box rgb(240,234,255) Agents · Cognition
        participant A as Responsible role / output adapter
    end
    box rgb(255,236,239) Actions · Shell and execution
        participant X as Shell / ActionsContainer
    end
    UI->>A: request and original reply identity
    A->>A: validate the caller and the effective catalog
    A->>X: round.push or node.call with the bound owner
    X->>X: prepare with the submitted call protocol (ticket / resources / budget)
    alt ActionCall
        X->>X: Channel FIFO / phase dependencies
    else Direct Node call
        X->>X: bounded direct execution slot
    end
    X->>X: arbitrate resources, obtain live permit and execute
    X->>X: recheck conditions, perform work, validate output
    X-->>A: correlated outcome
    A-->>UI: resolve original typed reply
```

<a id="ui-requests-and-business-execution"></a>

The [Action lifecycle responsibility matrix](#action-lifecycle-responsibilities) defines registration, authorization and validation ownership for both this deterministic UI path and model-generated calls.

Agents validates its effective catalog at admission and revokes ongoing authority by explicitly cancelling the execution scope. The business executor rechecks current conditions after queueing. Preparation has no business effects; its single-use credential is tied to the container catalog revision. Rejection, cancellation and shutdown discard retained preparation. Result delivery retry never reruns business work.

UI request sources, cognitive consumers and business owners are separate. Missing consumers, full capacity, closed roots and stale generations fail explicitly. Replies resolve the original request. Model-selected operations and deterministic UI requests use the same registered business functions and validators. Local navigation does not create an inference round. Full history and media use private typed attachments rather than model parameters. Root-owned mutations, title jobs and observations survive page lifetime. See [Actions](Actions/README.md), [execution Shell](Actions/Support/Shell/README.md) and [Agent adapters](Agents/Support/README.md).

#### Two UI interaction paths

ApplicationControl converts wake-name settings requests to native [Speech.WakeName](Actions/Tree/Speech/Detection/README.md) commands. Assistant receives a read-only Node client. Speech retains acoustic templates and persistent reply files. A confirmed isolated call uses direct playback outside the model round.

UI interactions are classified by responsibility: **presentation-only interaction** changes local presentation, while **business interaction** requests business data or operations. Touch and voice are input methods, not the classification criterion.

**Business interaction** follows the Agent-to-Actions path and has two input branches. A native page sends a typed business request to its perception Agent. The Agent can answer directly or invoke an installed Tool by its canonical path, independently of the model’s mounted nodes. Voice input passes through speech perception, then reaches a cognitive Agent for intent interpretation and call selection. When either branch needs an Actions operation, it reaches the same installed handler.

**Presentation-only interaction** responds directly to local presentation interactions such as navigation, dragging and expansion. These interactions update presentation state without entering Agent decision-making or Action execution. A page can use both paths according to the responsibility of each operation.

```mermaid
flowchart TB
    subgraph Paths["Interaction paths"]
        direction LR
        subgraph Direct["Presentation-only interaction"]
            direction TB
            Click["Click / gesture"] --> Local["Local presentation<br/>e.g. navigate, drag, expand"]
        end
        subgraph Controlled["Business interaction · Agent-controlled"]
            direction LR
            subgraph TouchPath["Touch"]
                direction TB
                Touch["UI business request"] --> Owner["Responsible Agent"]
                Owner -->|internal Tool| TouchActions["Actions"]
                TouchActions -->|data or error| Owner
            end
            subgraph VoicePath["Voice"]
                direction TB
                Voice["Voice input"] --> Perception["Speech perception"]
                Perception -->|publish speech fact| VoiceGateway["Gateway"]
                VoiceGateway -->|deliver subscribed fact| Cognition["Cognitive Agent"]
                Cognition -->|execution request| VoiceActions["Actions"]
            end
        end
    end
    Local --> UI["UI<br/>Presentation state and rendering"]
    Owner -->|typed reply| UI
    VoiceActions -->|business result| Cognition
    VoiceActions -->|Home window or feedback| UI
    style Paths fill:transparent,stroke:transparent
    style Direct fill:#e7f6fc,stroke:#3985a4
    style Controlled fill:#faf7fd,stroke:#8261b5
    style TouchPath fill:transparent,stroke:transparent
    style VoicePath fill:transparent,stroke:transparent
    style UI fill:#e7f6fc,stroke:#3985a4
```

Both input paths use the same ActionsContainer. Actions owns business execution and submits presentation updates through injected UI interfaces; UI owns the resulting state and rendering. Execution feedback returns to the requesting Agent and does not automatically become displayed content. Direct responses remain limited to presentation responsibilities; device effects and domain lifecycle coordination belong to the Agent-to-Actions path.

**Routing rule for development:** keep changes limited to UI presentation state on the direct path. Route business data queries or mutations, persistence, device operations and domain lifecycle coordination through the responsible Agent → Actions. Classify by the actual effect, not by whether the input is a click or voice command. A combined interaction may use both paths: opening a page is presentation-only, while loading its business data uses the business path; closing a window that must stop capture requires business lifecycle coordination. UI handlers submit business intent rather than implementing the business operation themselves. Model-selected presentation commands target Home business windows or deliver feedback such as captions, expressions, Toast and Island updates. Native routes, pickers and form fields are operated manually. The page requests data from its perception Agent and renders the reply locally.

Execution and completion contracts follow the shared workflow above; local presentation details belong to the [UI module](UI/README.md).

#### Window presentation and domain lifecycle

UIContainer owns WindowState and the window renderer registry. Actions installs business window renderers alongside their lifecycle handlers. The UI root resolves page factories in NavigationState; Settings and History register manual destinations before business startup, and Album contributes a separate page and collaborative Home window. The installed Actions modules supply the public window State. ApplicationControl consumes typed window requests and invokes registered UI.Window functions through its local execution port. Actions delegates domain lifecycle to WindowContentLifecycle; CameraCoordinator retains media ownership independently of view mounting. `Camera.open` combines photo-window presentation with capture readiness and completes without a business value; `Camera.openVision` enables vision independently of that window.

Window capture waits for the mounted Home pane and uses the UI-owned surface. Actions retains the current image with its capture identity and exposes it through UI.screenshots State. Loading that Node makes the same current observation readable to every Agent. ActionTreePrompt supplies the text and raw attachment separately; Agent/provider adapters own encoding and model-request limits. Scene, window-revision and freshness checks still govern input execution. [Interaction execution](Actions/Tree/UI/README.md#window-interaction)

UI owns geometry, focus, stacking and presentation completion. Camera owns device leases and media disposition. Native close asks how to handle a pending recording. The explicit Camera.close command discards temporary previews and unsaved video. Windows have independent lifetimes. Task completion, cancellation/replacement and opening another window do not authorize closing Camera or discarding its previews. The Camera instructions describe explicit close/discard requests and confirmation after the Action receipt. A failed close retains the Task and window. Closing the capture window leaves independently enabled vision running. Camera exposes preview images to the model through its State and can save all pending photos in the current window session. See [window execution](Actions/Tree/UI/README.md) and [Camera](Actions/Tree/Camera/README.md).

#### Web browsing, source editing and artifact presentation

Remote browsing follows Agent → Actions.Web → UI WebKit. Scroll invalidates the prior image and returns measured displacement. Browse, history navigation, reload and explicit snapshots update Web.screenshot State; receipts identify the capture. The shared reader returns the current original bytes and descriptions through the uniform context interface. Page text and images remain untrusted observations. UI keeps remote Web and artifact pages in independent window sessions. Browsing creates a window unless an existing window is targeted. WindowState owns readable window identities and capacity; WebPageContainer owns page summaries. Execution ownership remains independent of shared screenshot visibility. See [Web](Actions/Tree/Web/README.md).

Assistant can mount Editor to create or open a workspace, then mount Editor.Files to inspect bounded selections and apply edits. The native Editor window keeps text input, tabs and navigation local. ApplicationControl handles window requests that need workspace data and calls Editor directly. A manual save checks the original contents of every changed file against the current workspace. Code projects save without rendering. Writer renders supported document entries in their Web render window and checks the render evidence before publication.

Delegated creation follows [Agent delegation](#assistant-agent-delegation) into the creative owner, whose authorized direct tools invoke the selected editing backend. Editor owns the workspace catalog, each caller's open editing sessions and selected workspace, deterministic edits, drafts, immutable publication and file/SQL compensation; Web owns workspace render windows, preview and render evidence; Storage owns confined files, the shared SQLite workspace catalog and version CAS. App injects these ports without owning the workspace index. Raw source flows through a backpressured content port rather than Assistant's XML protocol or history. The role-specific control/content loop belongs to [Writer](Agents/Writer/README.md). Writer accepts a goal without caller-assigned workspace identity. Actions holds the only workspace State: Editor publishes the catalog page, the workspaces open for Writer's editor identity and the selected one, and Web publishes the open render windows and their evidence. Every new delegation starts in the workspace-entry layer. Writer enables editing only after a successful open or create binds the delegation to the workspace selected by Actions. Each request checks that binding against live State. The entry layer searches and pages the catalog, opens, creates, closes or deletes workspaces. Creating or opening selects the workspace and restores and raises its source and render windows; opening changes no content. Every open workspace keeps its own editing session, with its buffers, cursors and undo history, so Writer may switch between workspaces or close one while editing. Workspace selection is independent of UI window focus, so the user may view one workspace while Writer edits another. It reuses creation reservations per delegation. The selected backend initializes the entry file with the new draft and returns its status for the editing context. The model saves or publishes explicitly, sends its report and calls AgentTask.finish separately. Finishing leaves selection and sessions unchanged. The control request that entered the workspace retains its original history identity.

Writer projects native tools from the installed Capability Tree. It invokes [Workspace](Actions/Tree/Workspace/README.md) with an editor grant. Rendering, saving, publishing, sending and task completion are distinct calls.

The app runtime defaults to [Vim](Actions/Tree/Vim/README.md) for new Writer instances. The launch override `MH_WRITER_EDITING_BACKEND=editor` selects Editor. Vim shares the caller's workspace session with Editor through the FunctionContracts `WorkspaceDraftAccess` port implemented by ArtifactService, so creation, selection, saving and publication are identical, and both use Web for rendering. Vim owns buffers, Vim commands, references and one Home window per open workspace. With the Vim backend, Writer samples all panes of the active tab through one internal `Vim.inspect` before each control request and generates source through `generateInsert`, which streams into a Vim insertion via VimService's `ArtifactStreaming` bridge.

Native Tool calls preserve JSON scalar arguments through Agents to Actions. The [Responses adapter](ModelKit/Language/LLM/OpenAI/README.md) forwards the original JSON. [Actions](Actions/Support/Contracts/README.md) binds matching scalars or parses strings according to the declaration.

Editor maps project snapshots into a stable project-scoped WebKit read root. Safe incremental preview disables scripts and uses UI's same-document update; explicit rendering executes the assembled files with viewport restoration. Text uses escaped presentation. Markdown preview, saved-work display and PDF share UI’s offline conversion to static HTML and Mermaid SVG images. Actions carries diagram diagnostics in the workspace observation. The creative role decides when to preview or inspect; UI owns DOM, gestures, zoom and transitions, while Actions/Storage own file rotation and cleanup. A rendering failure does not erase a persisted draft, and a saved file does not establish visual acceptance. Export reads an immutable snapshot and uses a separate UI rendering page for PDF. See [Editor](Actions/Tree/Editor/README.md) and [Web component](UI/Components/Web/README.md).

Content owners submit titles, operation subtitles and optional icons through Actions' existing UI presentation interface. UI validates display values and owns window layout without looking up business resources or interpreting Agent commands. HTML document titles do not rename the business window. Closing/minimizing a window does not terminate its creative task; explicit reopening and task control remain distinct operations. See [Window](UI/Components/Window/README.md) and [Writer window policy](Agents/Writer/README.md#delegation-and-scene-lifecycle).

### 4. Page navigation and visible page context

```mermaid
flowchart TB
    subgraph Interaction["UI"]
        Touch["Manual page navigation"]
        State["Navigation path / generation"]
        View["Visible destination /<br/>acknowledgment"]
        Facts["ui.navigation facts"]
    end
    style Interaction fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    subgraph Host["APP"]
        Forward["Home visibility notification"]
    end
    style Host fill:#eaf2ff,stroke:#5078b8,color:#203b64
    Touch --> State
    State --> Forward
    State --> View
    View -.-> State
    State --> Facts
```

Manual navigation updates UI-owned state through the UI composition path. App receives home-visibility changes separately and forwards them to the runtime. The destination acknowledges its own visibility. Model-driven input targets Home windows.

UI owns NavigationStack and path generations. A path change enters transitioning; a matching visible-page acknowledgment settles it. Settled does not mean data, animation or GPU completion. Details, object IDs, pickers and confirmation sheets remain distinct from the top-level path. Stale callbacks cannot overwrite the current detail.

Face remains a persistent sibling of navigation. WindowHost overlays only the retained home surface, below NavigationStack and the local Island. Navigation pages cover the home windows: UIContainer synchronously projects home visibility into window visibility while retaining window identity. The root-owned local Island stays above all pages in one scene overlay, retaining live updates, status-bar presentation and interactive expansion preferences across navigation. Writer records combine a live snapshot of Editor open sessions, Writer delegation activity and in-memory outcomes with workspace pages ordered by content modification time. Writer record queries return explicit next-page cursors through UI-owned DTOs; Writer determines pagination from bounded Storage lookahead. Workspace messages and delegations start newest first and load older records as the list reaches its bottom. UI retains loaded pages across child navigation. See [Writer records](UI/Settings/README.md#writer-records-and-workspaces). Settings/history/album preserve Face rendering and listening; the Camera window lifecycle controls capture independently of navigation. Minimize hides window rendering while retaining capture/recording demand; restore confirms current readiness; background clears capture intent and foreground requires an explicit reopen. `useStates` supplies page facts to subsequent decisions; execution checks live conditions. See [UI](UI/README.md) and [navigation](Actions/Tree/UI/README.md).

### 5. Actions context and model requests

<a id="model-context-composition"></a>
<a id="state-devices-resources-and-faults"></a>
<a id="tasks-model-decisions-and-history"></a>

```mermaid
flowchart LR
    Startup["Role startup paths"] --> Selection["Actions owner prompt selection"]
    Selection -->|explicit selection| Directory["Actions directory snapshot"]
    Directory -->|Markdown, manifest and raw media| Request["Agent model request"]
    Prompt["Role policy and output protocol"] --> Request
    History["History, peer facts and execution feedback"] --> Request
    Request --> Model["ModelKit"]
```

Assistant uses one Actions snapshot for the leading declarations and App workflow instructions and a separate latest State message after history. Available child summaries teach the model how to load deeper Nodes. Audio and images arrive as described byte attachments. Agents use PlatformKit to prepare size-limited JPEG copies for model requests and their request logs. The Agent message adapter puts media descriptions and delivery status in Latest State. One optional user message carries new text, selected images and supported audio. Media-only continuations omit the text part. Unsupported media references remain in the context. A direct host State read remains available for installed paths regardless of any selection.

A load or unload changes the next prompt. Each request freezes its visible inventory and resamples selected States. An XML Action can use an installed path without loading its Node. The role supplies identity, interaction and output policy. Actions reflects both XML Action signatures and native Tool input schemas. Writer adapts the selected Tool schemas to provider definitions for its workspace-entry or editing layer. Peer visibility is based on the actual communication adapter.

The request preserves complete native call and result groups, then inserts current facts near the latest user input. See [Assistant](Agents/Assistant/README.md#request-state-assembly) and [Agent resources](Agents/README.md#role-configuration).

### 6. State ownership, state machines and model observations

<a id="container-state-read-path"></a>

Actions Apps exclusively own public State declarations, schemas, localized descriptions, workflows and context projection. Foundation modules expose ordinary native results and typed operational statistics without model paths, State catalogs or context envelopes. Device owns host clock/language/power/network/permission/audio/accessibility facts; feature Apps own their UI and media States; Diagnostics owns engineering runtime observations.

```mermaid
flowchart LR
    Native[Native values and usage statistics] --> Bind[Injected app-owned readers]
    Bind --> Tree[Actions Node tree]
    Load[Caller load and unload] --> Tree
    Tree --> Text[Complete Markdown context]
    Tree --> Media[Described raw image and audio bytes]
    Text --> Agent[Agent request assembly]
    Media --> Agent
```

App binds existing service instances through narrow interfaces and Actions-owned DiagnosticsSources callbacks. It holds no cross-module State registry. The caller's selection controls visibility; recursive Markdown includes expanded Nodes and unexpanded child summaries. Every loaded State uses the same typed sampling and reflection path. Reads do not start services, request permission, execute commands or confer execution authority. Native observation time and request sampling time remain distinct; cross-owner sampling is not atomic.

ActionsContainer exposes one System [root](Actions/CapabilityTree.swift) and [Shell](Actions/Support/Contracts/ActionShell.swift) per installation. Ordinary Node calls have no Agent identity. The authenticated producer supplies optional [Agent and Gateway service references](Actions/Support/Injection/README.md) at Channel registration or explicitly for one direct call. System load and unload use the invocation credential on both routes. The router checks the role catalog and active round independently of service availability. Assistant binds its peer sender directly to the session lease. Send uses an invocation-bound peer adapter. The router authenticates the producer with AgentManager. The container registers class or actor instances by dynamic Swift type. One live object holds the grant for each type. Agents maps each live producer and interaction to an Actions execution handle independently of State ownership. [Managed State](Actions/Support/Contracts/ManagedState.swift) selects one installation domain for GlobalState and Speech.speaking and an owner domain for AgentTask.list and the hidden System.prompt field. A credential accompanies authenticated Tools separately from service injection. Generated Action contexts authorize writes to the executing Node. Reflection, reads and observations resolve the same fields. Channel closure ends observations. Owner retirement revokes access. A replacement of the same type can resume the in-memory values until installation shutdown. The AgentTask Node owns task storage, recovery, lifecycle and Island presentation. Neither the shared Nodes nor direct Tools retain these services. AgentOutputRouter validates producers and opens rounds on owner-specific root Channels. ToolDispatcher binds one permitted member. AgentPromptRegistry caches a [PromptTree](Actions/PromptTree.swift) handle for each role and session using dynamic discovery. Each handle uses the Channel credential. System.prompt keeps selection and usage history in private State through session closure and instance replacement. The role samples a frozen publication before building the request. Writer uses a fixed Tool projection and typed Node reads. AgentChatContextBuilder.actionTreeProjection projects the snapshot into declaration Markdown, manifest, current State and media. Provider encoding, including any Base64 representation, belongs to the request adapter. Shared App images/audio have no session owner, State grant or dialog reset. App lifecycle clears shared media, such as Camera clearing previews on closure. Optional granular readers remain available.

Actions Apps declare read-only State and implement changes through their Actions. Agents retain typed conversation and scheduling data for their internal workflows. Diagnostics.Agents exposes lifecycle and queue activity only. See [Actions context](Actions/Support/Contracts/README.md#multimodal-state-interface) and [Agent context](Agents/Support/Context/README.md).

### 7. Capability declaration, resolution and execution routes

<a id="action-lifecycle-responsibilities"></a>

The startup phase connects the caller to the installed Actions catalog and the independent peer transport.

```mermaid
sequenceDiagram
    participant App as App lifecycle
    participant A as Agents
    participant X as ActionsContainer
    participant G as Gateway
    App->>X: Configure the business catalog and execution
    App->>G: Configure peer transport
    App->>A: Inject ActionsContainer and Gateway capabilities
    A->>X: Bind execution feedback
    A->>G: Bind peer endpoints
    A->>X: Submit Action, Tool or Control with original owner
    X->>X: Validate, admit, execute and settle
    X-->>A: Return Tool value or deliver scheduled feedback
    A->>A: Record outcome and advance the owning request
```

App owns construction, startup and shutdown. Agents resolves model output against declarations visible in that request and correlates outcomes with the original role, session and round. Actions owns registration, argument validation, scheduling, resource policies, execution and cleanup. Gateway checks peer identity, channels and transport capacity for role messages. The Actions ledger retries scheduled feedback without repeating the business effect. Tools return directly to their caller.

The installed catalog accepts Action or Tool calls through the same registered handlers. Assistant uses XML Actions. Writer uses native tools for workspace and file operations. Both retain the same resources, validation and completion contracts. Platform permissions remain enforced by the native foundation. See [execution support](Actions/Support/README.md).

#### App-root capability interfaces

Each shipped Actions App exposes a root Node with direct App.action and App.state addresses. Editor additionally exposes Editor.Files: the parent owns workspace operations and the child owns file operations. Vim exposes Vim.Files the same way for the directory tree and cross-file search. Settings exposes Bluetooth, Models and Provider children. These own peripheral control, grouped model inventory and confirmed cloud configuration respectively. Album remains flat. Loading the parent lists the child summary and load hint; loading the child exposes its own interface. Loading an App reveals its complete direct inventory and Instructions. Implementation services and source files do not themselves introduce a model-visible Module; child Nodes are explicit declarations. Shared tree mechanisms retain nested-Node support and unexpanded capability counts for general use. Each Node owns localized atomic documentation and optional bilingual workflow guides in its Resources; child resources follow the Node hierarchy by convention. See [App authoring](Actions/Tree/README.md).


### 8. Function Token and Action Call protocol

```mermaid
flowchart TB
    subgraph Model["MODELKIT"]
        M["Text fragments / native call<br/>events"]:::model
    end
    style Model fill:#eeefff,stroke:#747bb8,color:#3c426d
    subgraph Cognition["AGENTS"]
        P["Incremental Function Token<br/>parsing"]:::agent
        C["Frozen catalog / Action<br/>alias resolution"]:::agent
        E["Ordered calls with<br/>start / end boundaries"]:::agent
        N["Native Tool call parsing"]:::agent
    end
    style Cognition fill:#f0eaff,stroke:#8261b5,color:#463065
    subgraph Execution["ACTIONS"]
        X["Execution Shell · channel and group scheduling,<br/>direct calls &amp; execution"]:::action
    end
    style Execution fill:#ffecef,stroke:#b86178,color:#6b2b3d
    M -->|"streamed text"| P
    P -->|"aliases / string<br/>parameters"| C
    C -->|"ActionCall and scope<br/>boundaries"| E
    M -->|"complete native call"| N
    N -->|"NodeInvocation through the local port"| X
    E -->|"Assistant round · Round.push"| X
    classDef action fill:#ffecef,stroke:#b86178,color:#6b2b3d
    classDef agent fill:#f0eaff,stroke:#8261b5,color:#463065
    classDef model fill:#eeefff,stroke:#747bb8,color:#3c426d
    linkStyle 0 stroke:#3985a4,stroke-width:1.5px
    linkStyle 1 stroke:#5078b8,stroke-width:1.5px
    linkStyle 2 stroke:#5078b8,stroke-width:1.5px
    linkStyle 3 stroke:#3985a4,stroke-width:1.5px
    linkStyle 4 stroke:#5078b8,stroke-width:1.5px
    linkStyle 5 stroke:#5078b8,stroke-width:1.5px
```

ModelKit supplies output fragments. AgentGenerator joins incomplete tags and verifies complete XML against the model-visible Action index shared by the round. Hidden members are excluded before sampling and schema generation. Visible unloaded Actions remain callable. The visible inventory controls discovery and usage credit. Agents reports exact model Action paths in output order alongside System commands. The registered type’s [PromptSelection](Actions/Support/Contracts/CapabilityTree/PromptSelection/README.md) expands the owning Node even when the arguments fail validation. State sampling waits for the next publication. ActionCall retains the resolved member through the ordered role output. The bound ActionShell opens one Action batch under the owner lease, admits scheduled calls in order and returns a replayable settlement. ActionsContainer verifies the installed member before preparation. Native NodeRequest values reach the same execution machinery without a text round trip. System context commands resolve the owner field at Round admission. Native Tool results return through the role adapter.

Only Assistant generation admits scheduled Actions. Its live owner, input and open round must match. Natural text starts synthesis, then the round accepts `Speech.Playback.speak(audioID:)` and `Avatar.print(text:)` on their respective Channels. Native model calls and code-owned workflows such as peer notices execute as direct Tools. All roles share one installed function table and one canonical ActionIdentifier. Owner-typed State and Event keys select installed readers and streams.

#### Direct Action and Tool execution

```mermaid
sequenceDiagram
    participant R as Calling Agent
    participant X as Actions
    alt Native Tool call
        R->>X: execute(invocation, owner)
        X-->>R: Completion
    else Scheduled Action
        R->>X: enqueue(invocation)
        X-->>R: Execution ID
        X-->>R: Start, control and terminal feedback
    end
```

Paired Action and round boundaries keep the original execution identities. Control requests address an execution ID. Actions owns scheduling and result delivery. Agents correlates results with the original input and round.

| Boundary              | Contract                                                                                                                                                                                                                                                       |
| --------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Function Token syntax | Natural text and restricted XML. The Action declaration authorizes a self-closing call, a start/end pair or both. Controls use self-closing tags outside groups. |
| Context commands | System validates self-closing load and unload commands. The Shell invokes the System handler with the verified lease and records each result in round order. |
| FunctionToken         | An Agent-local text fragment, self-closing call or paired boundary. Its boundary is independent of provider tokenizer tokens and network fragments. Incremental parsing handles incomplete UTF-8 and markup across fragments.                                    |
| ActionCall            | A FunctionRequest and optional scope boundary. Swift calls preserve native scalars. Agents verifies XML attributes against the installed schema and retains the resolved member.                                     |
| Paired Action boundaries | Start and end travel as ordered Action calls. The Shell matches instances, runs each phase on the selected lane, and delivers one logical terminal to the caller. |
| Execution envelope    | OutputEnvelope supplies producer and processing correlation separately from ActionCall. Agents forwards the verified or generated request to Shell with the original execution owner. |

For example, when the current catalog includes the loaded Expression Action, permits the Expression Channel and the role configures natural-text mapping:

```xml
<wait>
    <express emotion="happy"/>
</wait>
Hello! How can I help you today?
```

The parser emits a `wait` opening, an `express` call, a `wait` closing and the following text. Agents resolves each tag against the mounted Actions catalog. The role's text mapping converts the sentence into its configured speech and caption calls.

The role submits calls through the local execution port in emission order. The Shell runs the Wait opening on the source root Channel and releases the expression to its business Channel. The Wait closing joins that expression before the Shell releases the speech and caption. A self-closing `<wait time="3"/>` starts its timer when it reaches the head of the source root Channel. Earlier business calls may continue during those three seconds.

A complete opening can reach Actions while the model is still generating the body. Invalid self-closing calls can produce individual rejection events. An unauthorized opening, malformed nesting or incomplete pair fails generation. Interruption joins outstanding Actions and unwinds active groups. Effects already performed can survive interruption.

Native Tools use their own complete-call parser and execute concurrently through Actions' direct dispatcher. [Generation grammar and limits](Agents/Support/Core/Generation/README.md) · [Call and correlation contracts](Agents/Support/Core/Output/README.md)

### 9. Channel ordering, wait and resource ownership

```mermaid
flowchart TB
    subgraph Boundary["AGENTS"]
        Request["AgentExecutionPort"]
        Result["Return to caller or deliver in-process feedback"]
    end
    subgraph Shell["ACTIONS SHELL"]
        Calls["Actions endpoint"]:::action
        Main["Main FIFO per Agent incarnation<br/>phase dependencies"]:::action
        Queue["Shared business FIFO per Channel<br/>enqueue on main release"]:::action
        Direct["node.call · bounded direct<br/>work"]:::action
        Resources["Resource arbitration / live<br/>permit"]:::action
        Join["Join actual completion /<br/>cancellation"]:::action
        Release["Release matching occupancy"]:::action
    end
    style Shell fill:#fff5f6,stroke:#b86178,color:#6b2b3d
    subgraph Execution["ACTIONS EXECUTION"]
        X["Recheck conditions / execute<br/>/ native cleanup"]:::action
    end
    style Execution fill:#ffecef,stroke:#b86178,color:#6b2b3d
    Request ==>|"identity-bound invocation"| Calls
    Calls -->|"action.call"| Main
    Main -->|"source-main execution"| Resources
    Main -->|"release in token order"| Queue
    Calls -->|"tool.call"| Direct
    Queue -->|"eligible work"| Resources
    Direct --> Resources
    Resources ==>|"execute with authority"| X
    X -.->|"actual terminal<br/>evidence"| Join
    Join -->|"after joined work"| Release
    Join -.->|"tool.call.result / action.call.result"| Result
    Role["Calling Agent instance"] -->|"tool.call / action.call"| Request
    Result -.->|"deliver terminal to caller"| Role
    classDef action fill:#ffecef,stroke:#b86178,color:#6b2b3d
    classDef gateway fill:#fff2d9,stroke:#bf842c,color:#694511
```

One Actions Shell serves the App scope. Each registered execution handle has its own leased root Channel and each owning node path has one shared Channel FIFO across Agents, sessions and rounds. The Shell owns lexical scope stacks. Actions declares required resources and owns device operations. [Shared execution](Actions/Support/Execution/README.md) arbitrates those resources for scheduled Actions and direct Tools. Agents selects role takeover policy and App injects opaque policy values and native stop callbacks. The Shell compares neutral endpoint identities without understanding role semantics.

Admission reserves bounded capacity. A binding with no business channel executes on its source root Channel. A named call traverses the shared FIFO at each prefix of its Node path in emission order. A start waits for earlier phases forwarded through its node, including other Agents' phases on shared nodes. Once start completes it releases the slot and enables the body. End waits at its destination until the body has finished; meanwhile later calls of the same source wait behind it there and other sources pass. A self-closing Wait sleeps when its handler starts on the root and holds later tokens from that source. A paired opening with `time` first joins earlier releases and then runs its timer before dispatching the group. Other sources can enter the same business Channel first. A trailing timer participates in round settlement. The return path uses the caller's dedicated result channel. [Shell scheduling algorithm and timing examples](Actions/Support/Shell/README.md#scheduling)

Different Channels may run concurrently subject to live resource permits. An opening wait joins earlier released work from its main before the group starts. The closing wait joins work inside its group before later tokens advance. Handler failures retain their outcomes and allow eligible work to advance. A failed closing phase marks round cleanup unconfirmed under every feedback policy. Actions retains the round delivery outcome independently of the diagnostic history. Decisions requiring real outcomes wait for feedback. Accepted ToolCalls execute concurrently through the bounded direct dispatcher and share resource admission. A Tool uses direct execution and returns its result to the caller. The calling Agent can await each Tool before issuing the next, or submit independent calls concurrently and await their individual results. Actions schedules ActionCalls using its Channel FIFOs, paired groups and resource permits.

Actions derives the shared scheduling FIFO from the full owning node path at admission. Camera.startRecording, Camera.takePhoto and Camera.stopRecording all use Camera. Root functions execute on the registered source root Channel. Gateway channels carry peer Signals.

Owners, leases and revocable permits fence writes. Closing a session or endpoint joins selected stops and returns their native cleanup errors through the Actions management port. Direct conflicts fail immediately. A scheduled Action can wait for a single resource when its definition explicitly allows waiting. Configured takeover blocks new writes, stops and joins the old owner, then grants authority. A timeout is not completed cleanup; late cleanup cannot grant a revoked request or replay an effect. Occupancy does not become a replacement device-health state. See [Scheduling](Actions/Support/Shell/README.md#scheduling) and [Resources](Actions/Support/Execution/README.md#resources).

### 10. ReACT continuation and execution feedback causality

```mermaid
sequenceDiagram
    box rgb(240,234,255) Agents · Cognition and adapters
        participant A as Decision / round owner
        participant B as Input / output adapters
    end
    box rgb(238,239,255) ModelKit · Inference
        participant M as Chat capability
    end
    box rgb(255,236,239) Actions · Shell and execution
        participant X as Shell / ActionsContainer
    end
    A->>B: roundStarted
    B->>X: RootChannel.start for scheduled Actions
    X-->>B: bound round handle
    B-->>A: local round start feedback
    A->>M: frozen catalog, context and current input
    M-->>A: text fragments / native call events
    A->>A: parse, resolve, authorize and register calls
    A->>B: canonical output with call / round identity
    alt Context command
        B->>X: Round.push with a verified lease
        X->>X: validate and commit System.prompt
    else Business call
        B->>X: Round.push or direct Node call
        X->>X: prepare and execute under resource permits
    end
    par Generation closes
        alt Normal completion
            A->>B: actionsSubmitted after ordered admissions
            B->>X: Round.end
            X-->>B: replayable Action settlement
            A->>B: roundFinished after this generation's Tools return
        else Fatal stream failure
            A->>B: roundAborted
            B->>X: cancel the round and join cleanup
        end
    and Calls execute
        opt Scheduled Action starts
            X-->>B: execution start
        end
        X-->>B: Action feedback or direct Tool result
        B-->>A: role-local result handling
    end
    X-->>B: ordered RoundResult or joined cancellation evidence
    B-->>A: local round terminal with scheduled Action facts
    A->>A: merge Tool and local outcomes and evaluate continuation
    opt business output or real failure requires another decision
        A->>M: refreshed facts and execution observations
    end
```

After the Shell acknowledges the Action round, Agents submits a frozen request to ModelKit, resolves streamed output against its catalog, and submits the calls through its local Actions execution port. The Shell settles scheduled Actions and feedback independently of direct calls. Assistant waits for its own Tool results and the Action settlement before making a continuation decision. The full-duplex Assistant buffers incoming signals while execution settles. Before dispatching the next batch, it also finishes the same-session admissions already in progress when settlement started. See [Assistant full-duplex interaction](#assistant-full-duplex-interaction).

Call completion, delivery, round closure and the next inference are separate boundaries. Results retain the operation, input, round, execution ID and opaque cognitive correlation. Agents validates the original interaction and interprets turn and Task semantics. Late results cannot target the latest chat or awaken a replacement owner. Reply barriers also join synthesis and playback before continuation.

Assistant associates each source-bearing reply Action with its call identity and source text. At interruption admission it captures the current candidates. On interruption, Agents cancels the execution scope and joins outstanding round delivery through the Actions management port before confirming cleanup. Assistant then checkpoints function tokens whose mapped Actions all completed successfully. Speech playback and its caption share a token. Incomplete tokens are omitted, and retained ranges are joined in source order. Assistant projects a separate interruption system message into the next model request. Only the model request log stores the serialized marker.

Model-generated business values, rejected calls and real call failures can become execution observations. After round settlement, Assistant groups eligible new input with the continuation in one request. The leading system message contains policy and declarations. History precedes the Latest State system message, optional XML Observations system message and optional new user input. Native Tool continuations preserve complete call/result pairs. A successful Void call or pure cancellation only settles execution. Runtime-generated speech and presentation calls can affect cleanup and diagnostics, while their receipts stay outside model observations. Transport, parsing, lifecycle and cancellation failures do not automatically retry device effects. Partial and unknown effects and cleanup failures retain their evidence. On the next request, the Assistant can restore confirmed business results from the failed round's journal without executing the calls again. Action deadlines belong to execution; conversation has no hidden universal TTL. See [Assistant continuation](Agents/Assistant/README.md#results-history-and-continuation), [Results](Actions/Support/Shell/README.md#results-and-feedback) and [ExecutionRuntime](Actions/Support/README.md).

### 11. Listening, ASR and sound-source observations

```mermaid
sequenceDiagram
    box rgb(231,246,252) UI
        participant UI as Listening UI
    end
    box rgb(240,234,255) Agents
        participant S as SpeechPerception
        participant A as Assistant
    end
    box rgb(255,242,217) Gateway
        participant G as Bound ports
    end
    box rgb(255,236,239) Actions
        participant X as Voice service
    end
    box rgb(234,247,237) PlatformKit
        participant P as Microphone
    end
    box rgb(238,239,255) ModelKit
        participant M as Enhancement / VAD / Smart Turn / ASR / Zipformer
    end
    UI->>S: typed listening request
    S->>S: validate the UI gesture and generation
    S->>G: tool.call for listening
    G->>X: forward listening Tool request
    X->>X: commit Speech.listening and publish its revision
    X-->>S: committed intent for peer publication
    X->>P: authorize and start capture
    P-->>X: single ordered PCM stream
    X->>X: validate mono/W audio
    X->>X: sample the input meter
    Note over X: Meter updates run alongside ordered speech processing
    opt Denoising enabled for this capture
        X->>M: 48 kHz enhancement input
        M-->>X: enhanced PCM or explicit failure
    end
    X->>X: stateful 16 kHz conversion / capture-time slices
    X->>P: read native playback intervals
    X->>M: VAD and ASR with playback-aware onset
    M-->>X: VAD and recognition output
    X-->>S: ordered voice activity and progress
    S-->>G: VAD onset, capture and window progress
    G-->>A: deliver VAD facts
    opt Zipformer enabled on full-duplex capture
        X->>M: probe the same voiced PCM
        M-->>X: keyword match
        X-->>S: candidate and timestamp
        S-->>G: keywordMatched
        G-->>A: deliver keyword fact
    end
    X-->>S: transcript preview
    S-->>G: ASR partial for explicit subscribers
    opt Silence endpoint and Smart Turn selected and ready
        X->>M: Score the current turn tail
        M-->>X: End-of-turn probability
    end
    X-->>S: endpoint and final transcript
    S->>G: tool.call for final caption and seal
    G->>X: forward caption requests
    S-->>G: ASR final with text, empty result or failure
    G-->>A: final with utterance identity and onset evidence
    X->>X: reset full-utterance state / resume eligible audio
    X-->>UI: low-rate measurement through injected observation port
    X->>UI: present spectrum / diagnostic facts
```

Native code subscribes to [Speech.Recognition](Actions/Tree/Speech/Recognition/README.md) and [Speech.Synthesis](Actions/Tree/Speech/Synthesis/README.md) through the installed Actions tree. The voice endpoint shares typed Event sources with the recognition admission workflow and synthesis queue. These streams carry transcript revisions and production facts. Raw audio stays with the owning services. Role-to-role observations retain their authenticated Gateway path.

Speech owns shared consent, route-aware holds and the listening revision. SpeechPerception forwards user gestures and publishes committed changes to Assistant. Speech.Detection manages recognition turns and calls ModelKit for VAD, optional end-of-turn scoring and ASR. Actions coordinates microphone permission, capture readiness and shutdown through PlatformKit. PlatformKit owns the native capture generation, which Speech.Detection uses to fence its audio subscription. Read subscriptions alone do not open the microphone. The role subscribes to typed results before admitting input. Final publication is acknowledged before retirement.

Speech.Detection selects and validates mono/W audio for capture-scoped preprocessing with optional 48 kHz ModelKit enhancement, then stateful conversion to 16 kHz for the shared VAD/ASR path. The durable denoising preference is snapshotted when capture observation starts. PlatformKit retains native Voice Processing and echo cancellation; spatial measurements use the original capture. Processing stays in the single ordered PCM consumer, without a second native queue. Enabled enhancement failure is reported through perception recovery rather than silently bypassed. See [preprocessing](Agents/SpeechPerception/README.md#optional-speech-enhancement) and the [enhancement contract](ModelKit/Speech/Enhancement/README.md).

A listening stop clears the interaction session’s pending Assistant inputs, including failed batches and pending judgments. A manual restart restores speaking. Automatic capture recovery preserves the existing speaking gate. Speech.setListening uses the direct Actions interface. Speech commits the policy and applies its revision directly. SpeechPerception forwards the accepted decision to Assistant. Stop revokes consent and joins native capture cleanup without cancelling and joining its own reply execution. Reply completion cannot renew consent; a fresh screen hold or explicit user start is required. The owning [Listening design](Actions/Tree/Speech/README.md) defines the local lifecycle and failure details.

Speech.Detection validates capture layout, rate and sequence before preparing model input. VAD and capture-scoped adaptive level gates jointly admit speech to ASR. SpeechPerception publishes VAD capture, onset and progress, ASR partial and final, and Zipformer keyword matches in the interaction session. Assistant subscribes to VAD, ASR final and keyword matches. A final can carry empty text or a recognition failure. Sound-source observations use their own channel. See [SpeechPerception](Agents/SpeechPerception/README.md).

SpeechPerception publishes the resulting facts through Gateway to Assistant. VAD, ASR and keywords use separate channels. UI shows user and reply captions independently. See [Assistant full-duplex interaction](#assistant-full-duplex-interaction) for how the Assistant uses these facts.

Speech owns the shared `Speech.speaking` gate for Assistant Chat requests and Speech playback. The independent shared `Speech.listening` policy controls microphone listening. Assistant restores the saved gate through `Speech.setSpeaking` on a fresh installation and reads the live State for admission. A current acoustic name match can open the gate and interrupt an active reply according to two independent saved preferences. SpeechPerception separates continuous enrollment audio into three VAD-delimited takes. After explicit save, it compares the live encoder stream with the three validated templates. The Assistant reads the confirmed written name for its model requests. In quiet, the selected Decision also judges final ASR for semantic wake. The wake agreement can include an exact phrase. A current positive result reopens speaking and admits the same utterance once. A negative result or failure preserves quiet. Storage records judgments in `listening_dialogs`. See [Assistant input](Agents/Assistant/Input/README.md#speaking-and-quiet).

#### Playback-aware speech admission

PlatformKit keeps bounded native playback intervals available to the read-only capture port. Speech.Detection queries the interval for each slice using its original PCM capture time. The onset policy includes a 200 ms tail and the short endpoint uses actual playback. The Speech coordinator registers playback directly with the synthesis queue. AssistantSpeechOutput observes the resulting phase. See [speech admission](Agents/SpeechPerception/README.md#capture-admission-and-playback) and [PlatformKit audio](PlatformKit/Audio/README.md).

Actions retires failed capture and owns one bounded recovery attempt per explicit listening session. PlatformKit rebuilds the stopped audio graph. Speech retains listening intent and Agents retains the current decision. User stop and root shutdown retain cancellation and join authority. See [Listening recovery](Actions/Tree/Speech/README.md#采集故障隔离与受限恢复).

### 12. Reply synthesis, playback and listening restoration

```mermaid
sequenceDiagram
    box rgb(240,234,255) Agents · Reply
        participant A as Assistant
    end
    box rgb(255,242,217) Gateway
        participant G as Execution ports
    end
    box rgb(238,239,255) ModelKit
        participant M as TTS
    end
    box rgb(255,236,239) Actions
        participant T as Speech synthesis queue
        participant C as Session PCM
        participant P as Playback
    end
    box rgb(234,247,237) PlatformKit
        participant N as Audio output
    end
    A->>T: prepare text with input ID
    T->>C: reserve audio stream
    T-->>A: admitted audioID
    par produce ordered PCM
        T->>M: synthesize when producer starts
        M-->>T: PCM frames
        T->>C: append / finish / fail
    and consume and play
        A->>G: authorized playback ActionCall
        G->>P: forward action.call to the scheduler
        P->>P: check playback admission
        P->>C: borrow matching stream
        C-->>P: PCM stream
        P->>N: play and await actual drain
        N-->>P: drained or stopped
        P->>C: release or fail the stream
        P->>P: join listening restoration
        P-->>G: action.call.result with playback outcome
        G-->>A: correlated terminal result
    end
    A->>A: join reply / synthesis / playback barriers
```

The wake-word editor prepares its reply before playback. The selected speech provider generates PCM during save. Storage publishes a WAV under Resources/Audio and the profile records its fileID. An isolated wake issues an internal Speech.Playback.speak Tool Call with this fileID and ignores a busy playback result. Both sources use the same native playback controls and execution-scoped activity feedback.


Assistant maps a caller input to an opaque Speech grant, then submits text and receives a single-use AudioCache ID. Agent session correlation stays in Assistant. Speech.Playback owns provider calls, bounded FIFO admission and joined cancellation. Actions checks out the matching single-use stream and waits for native output drain. Synthesis admission, producer completion, playback drain and listening restoration are joined separately.

When listening stops through the Speech Action, Actions joins microphone release while the reply can continue. PlatformKit moves any active playback to its output-only graph and keeps later replies on that graph until an explicit capture start. See [native audio](PlatformKit/Audio/README.md#playback-completion-and-failure).

A confirmed onset enables SpeechPerception to report PCM energy independently of playback and ASR completion. Energy recovery follows a sustained drop below the current band or capture retirement. SpeechPerception publishes voice activity, ASR, keyword and sound-location facts on separate Signal channels. Gateway preserves delivery order for each channel and subscriber. Assistant retains that session’s energy and applies it to the active or next `speak` execution. Pause and resume use the injected Actions execution port. Actions returns typed start and control feedback to the initiating role. Independent `Speech.Playback.setVolume` calls set the gain for current and future playback, including between replies. Actions owns execution lifecycle and playback volume. PlatformKit confirms the player state after the native transition, including a fade before pausing and after resuming. ASR and other Actions continue. An accepted interruption cancels the target reply through the existing cleanup path. Playback control follows the executing instance, and speech energy follows the capture and utterance.

On restricted audio routes, the voice coordinator obtains playback admission after the current utterance finishes and pauses recognition. It joins eligible restoration after playback settles. Phone and headset routes with confirmed combined Voice Processing (echo cancellation and noise suppression) continue recognition during playback; Bluetooth is not a reason to disable duplex. Native mono capture fails explicitly when that processor cannot be enabled. Restoration checks listening consent, capture identity and other audio owners. SpeechPerception controls admission and publication. Assistant manages reply generation, waiting and cancellation. Writer uses its own Island presentation. Playback and restoration each report their outcomes. See [Assistant speech](Agents/Assistant/README.md#presentation-speech-and-cleanup), [Speech](Actions/Tree/Speech/README.md) and [Speech playback](Actions/Tree/Speech/Playback/README.md).

### Assistant full-duplex interaction

```mermaid
flowchart TB
    Capture["PlatformKit<br/>Audio capture"]:::platform
    Speech["SpeechPerception"]:::agent
    Peers["Writer and other Agents"]:::agent
    Input["UI<br/>User input"]:::ui
    Signals["Gateway<br/>Signal delivery"]:::gateway
    Assistant["Assistant<br/>Decision, queue and round settlement"]:::agent
    Models["ModelKit<br/>Decision and reply inference"]:::model
    Execution["Actions Shell<br/>Scheduling and direct execution"]:::action
    Effects["Actions<br/>Business execution"]:::action
    Device["PlatformKit<br/>Audio playback and device I/O"]:::platform
    Presentation["UI<br/>Conversation presentation"]:::ui
    Records["Storage<br/>Message and Task records"]:::storage
    Capture -->|"PCM and duplex capability"| Speech
    Speech -->|"VAD activity, ASR final and keywordMatched"| Signals
    Peers -->|"Authorized messages"| Signals
    Signals -->|"Speech facts and verified peer reports"| Assistant
    Input -->|"Typed user input"| Assistant
    Assistant <-->|"Requests and model events"| Models
    Assistant -->|"action.call / tool.call / action.control"| Signals
    Signals -->|"registered execution request"| Execution
    Execution -.->|"action.call.result / tool.call.result / action.execution.event"| Signals
    Signals -.->|"addressed result or lifecycle event"| Assistant
    Execution <-->|"Scheduled calls and outcomes"| Effects
    Effects -->|"Playback and device commands"| Device
    Effects -->|"Captions and status"| Presentation
    Assistant -->|"Message and Task commits"| Records
    classDef agent fill:#f0eaff,stroke:#8261b5,color:#463065
    classDef gateway fill:#fff2d9,stroke:#bf842c,color:#694511
    classDef action fill:#ffecef,stroke:#b86178,color:#6b2b3d
    classDef ui fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    classDef platform fill:#eaf7ed,stroke:#56936a,color:#2c573a
    classDef model fill:#eeefff,stroke:#747bb8,color:#3c426d
    classDef storage fill:#faf3e4,stroke:#a18a4c,color:#61512a
```

Assistant owns both voice interruption paths. With keyword detection enabled, SpeechPerception publishes a Zipformer match computed by Speech.Detection from the same audio used for ASR. Assistant checks the configured label and current reply before admitting it. A final can start Decision and a matching keyword can still interrupt the same reply. The first accepted interruption installs the shared cleanup barrier, retires Decision work for that reply and leaves ordinary input admission available. The Decision tab records both the model classification and accepted keyword interruptions. Keyword entries carry the ModelKit model identity and cumulative inference time and SpeechPerception's onset-to-detection time. ApplicationControl sends explicit stop requests through `agent.interruption.v1`. See [Assistant input](Agents/Assistant/Input/README.md#speech-activity-and-listening-signals).

#### Interruption and continuation

```mermaid
flowchart LR
    Admit["Assistant accepts interruption"] --> Consent{"Listening enabled?"}
    Consent -->|Yes| Capture["Keep active onset and observe 64 complete VAD windows"]
    Consent -->|No| CancelWait["Speech observation cancelled or skipped"]
    Capture -->|Consent revoked| CancelWait
    Admit --> Cleanup["Join old generation and session Action cleanup"]
    Capture --> Boundary["64th window closes new onset admission"]
    Capture --> ASR["Settle qualifying candidates and their ASR finals"]
    Boundary --> Ready{"Speech observation and cleanup settled?"}
    ASR --> Ready
    Cleanup --> Ready
    CancelWait --> Ready
    Boundary --> Late["Later onsets use the ordinary input queue"]
    Ready -->|Yes| Dispatch["Dispatch the retained input batch"]
    Ready -->|Pending| Hold["Keep the queue"]
```

With listening enabled, the first 64 complete VAD windows after admission define the continuation interval. An onset already active at admission or starting by window 64 can wait for its complete ASR result beyond that point. A later onset enters ordinary admission and stays outside the retained batch. Cleanup and speech intake run in parallel. SpeechPerception publishes committed listening policy on speech.listening.policy.v1 through Gateway. Native capture applies the policy independently of delivery. On receipt, Assistant ends its continuation observation for a revocation. A capture replacement while listening is enabled restarts window counting. Unconfirmed Action cleanup holds dispatch and surfaces a diagnostic. See [Assistant continuation workflow](Agents/Assistant/Input/README.md#post-interruption-wait).

During ordinary generation, Assistant keeps admitting input while the round's Channels and feedback settle. Actions owns the effect ordering and execution results. Storage records dispatched requests, replies, Action results and Task commits. Independent Writer work may continue through an Assistant interruption. See [Assistant multi-Channel output](Agents/Assistant/README.md#input-timeline-and-channels) and [Actions scheduling](Actions/Support/Shell/README.md#scheduling).

### 13. Camera preview, vision and tracking

Vision settings provisions RetinaFace and MediaPipe Hand alongside YOLO Pose. ModelKit exposes standalone single-image detection ports for both additional resources. The live tracking path described here uses the pose port. [Vision contracts](ModelKit/Vision/README.md)

```mermaid
sequenceDiagram
    box rgb(240,234,255) Agents
        participant V as VisionPerception
    end
    box rgb(255,242,217) Gateway
        participant G as Bound ports
    end
    box rgb(255,236,239) Actions
        participant X as Camera and tracking
        participant P as Vision.Pose and Gaze
    end
    box rgb(234,247,237) PlatformKit
        participant C as Native camera
    end
    box rgb(238,239,255) ModelKit
        participant M as Pose capability
    end
    box rgb(231,246,252) UI
        participant UI as Preview and pose
    end
    V->>X: authorized camera Tool request
    X->>C: authorize and start capture
    C-->>X: preview frames
    X->>UI: independent native preview
    C-->>P: direct read-only frames
    P->>M: cadence-selected current frame
    M-->>P: pose inference
    P-->>V: paired observation, gaze and private presentation handle
    V->>X: direct presentation Tool request
    X->>X: check frame and UI generation
    X->>UI: matched frame / skeleton / gaze
    X-->>V: correlated Tool completion
    V->>G: perception.vision.pose.v1
    G-->>X: publish validated pose with capture identity
    X->>X: if enabled, follow the person under motor arbitration
```

Camera calls reach Actions through the local execution port. CameraCoordinator owns capture demand and leases and requests capture through PlatformKit, which owns the native session and checks platform permission. Preview and inference are independent: native preview and camera-only controls can work before the vision model is ready. Vision retains one inference and a latest candidate instead of queueing old frames.

Camera observations retain gravity-upright source orientation for inference and an independent native sensor-to-portrait reference for preview. Photo and movie capture use the rotation supplied from the active window. Actions forwards that immutable metadata; UI combines it with actual window interface orientation for shared video/skeleton/gaze geometry. Physical rotation does not force a portrait-locked preview into gravity-upright aspect-fill. Native capture ownership and the iPhone portrait interface policy remain unchanged. Detailed geometry belongs in [UI Camera](UI/Camera/README.md#interface-based-preview-geometry) and [Platform Vision](PlatformKit/Vision/README.md#capture-and-preview-orientation).

[Vision](Actions/Tree/Vision/README.md) owns cadence, motion evidence, target association and projection. The producer-bound execution port validates presentation calls. Actions validates frame sequence, freshness, orientation and UI generation. Model/overlay failure preserves valid native preview. NexArm selects tracking targets from fresh pose evidence under a live resource permit. See [Camera](Actions/Tree/Camera/README.md), [VisionPerception](Agents/VisionPerception/README.md) and [NexArm](Actions/Tree/NexArm/README.md).

Actions owns the capture-generation task. VisionPerception binds a scoped output consumer. The camera control request can complete while that session continues to submit presentation Tools and consume their correlated results. Suspension cancels and joins the session.

#### Shared capture and lens authority

Photo and background vision are independent Actions-owned demands over one PlatformKit Camera capability. Either demand keeps capture active; the second consumer reuses the same immutable native stream, and only the last close releases capture. Minimizing retains photo demand but unmounts its renderer. App background clears both demands and joins cleanup; foreground alone does not reopen either. YOLO/tracking is created only for visual demand and never drawn in the photo window.

UI owns actual surface ordering, safe-area geometry and presentation completion. Actions reads the same lensOwner projection as the buttons: the highest visible camera surface can switch; an expanded visible photo window outranks Face, while minimization yields to visible enabled Face vision. Other windows confer no camera rights. Transitions fence new switches and join admitted native work. PlatformKit alone changes input/captures photos; successful switching updates both displays, invalidates the old pose scope and reacquires tracking. Native running/facing/phase facts are published at platform.vision.camera, independently of business intent. Surface layout belongs to [UI Camera](UI/Camera/README.md) and [Window](UI/Components/Window/README.md).

### 14. Photo/video capture, App album and system export

[Camera](Actions/Tree/Camera/README.md#shared-previews-state-and-gallery) retains the newest 20 originals in memory. Shared Camera.preview publishes visible images on every mounted read. Loading and unloading change selection. Explicit save publishes an independent album media_N and preserves selection. Minimizing and backgrounding retain the cache. Close joins work and clears it. [UI Camera](UI/Camera/README.md) uses the same catalog for its gallery.

Camera.video describes the entire finalized recording and supplies up to four time-labelled sampled stills. Camera holds one temporary movie and caches selected JPEGs until replacement, discard or close. Shared Chat places metadata and attachment delivery status in Latest State. The current user message receives eligible images within the request budget. Continuous video and its audio are absent. A history view reads submitted images from independent request logs, with no cache or album fallback.

```mermaid
flowchart TB
    subgraph Interaction["UI"]
        Request["Typed capture / album<br/>requests"]:::ui
        View["Current preview / album grid<br/>/ detail"]:::ui
    end
    style Interaction fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    subgraph Cognition["AGENTS"]
        A["VisionPerception · authorization"]:::agent
        Context["Shared Chat · mounted Actions<br/>multimodal State per request"]:::agent
    end
    style Cognition fill:#f0eaff,stroke:#8261b5,color:#463065
    subgraph Execution["ACTIONS"]
        G["Bound camera / album Tools"]:::action
        Camera["Capture / savePhoto"]:::action
        Cache["Bounded preview memory<br/>originals / prepared JPEG"]:::action
        Preview["CameraPreviewStore · latest /<br/>explicit selections"]:::action
        Album["PhotoAlbumService · browse /<br/>import / delete / export"]:::action
    end
    style Execution fill:#ffecef,stroke:#b86178,color:#6b2b3d
    subgraph Native["PLATFORMKIT"]
        Capture["Camera capture"]:::platform
        Export["Photos add-only transaction"]:::platform
    end
    style Native fill:#eaf7ed,stroke:#56936a,color:#2c573a
    subgraph Persistence["STORAGE"]
        Store["Photo bytes / metadata / App<br/>album records"]:::storage
    end
    style Persistence fill:#faf3e4,stroke:#a18a4e,color:#61512a
    subgraph External["SYSTEM PHOTOS"]
        Copy["Independent system copy"]:::neutral
    end
    style External fill:#f4f5f8,stroke:#939bad,color:#414b60
    Request --> A
    A -->|"authorized call /<br/>private attachment"| G
    G ==>|"capture / disposition"| Camera
    G ==>|"private album Tool"| Album
    Camera ==>|"takePhoto"| Capture
    Capture -.->|"photo bytes ready"| Camera
    Camera ==>|"explicit save: publish original /<br/>commit App inclusion"| Store
    Camera ==>|"preview / disposition<br/>presentation"| View
    Album ==>|"read / import / delete"| Store
    Album ==>|"explicit export only"| Export
    Export ==>|"actual system<br/>transaction"| Copy
    Export -.->|"success / permission or<br/>write failure"| Album
    Album ==>|"page / operation<br/>presentation"| View
    Camera -.->|"actual capture result"| G
    Album -.->|"actual album result"| G
    G -.->|"correlated evidence"| A
    Camera --> Preview
    Preview --> Cache
    Preview -.->|"metadata + selected image bytes"| Context
    classDef action fill:#ffecef,stroke:#b86178,color:#6b2b3d
    classDef agent fill:#f0eaff,stroke:#8261b5,color:#463065
    classDef gateway fill:#fff2d9,stroke:#bf842c,color:#694511
    classDef neutral fill:#f4f5f8,stroke:#939bad,color:#414b60
    classDef platform fill:#eaf7ed,stroke:#56936a,color:#2c573a
    classDef storage fill:#faf3e4,stroke:#a18a4e,color:#61512a
    classDef ui fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    linkStyle 0 stroke:#5078b8,stroke-width:1.5px
    linkStyle 1 stroke:#5078b8,stroke-width:1.5px
    linkStyle 2 stroke:#bf842c,stroke-width:2.5px
    linkStyle 3 stroke:#bf842c,stroke-width:2.5px
    linkStyle 4 stroke:#bf842c,stroke-width:2.5px
    linkStyle 5 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
    linkStyle 6 stroke:#bf842c,stroke-width:2.5px
    linkStyle 7 stroke:#bf842c,stroke-width:2.5px
    linkStyle 8 stroke:#bf842c,stroke-width:2.5px
    linkStyle 9 stroke:#bf842c,stroke-width:2.5px
    linkStyle 10 stroke:#bf842c,stroke-width:2.5px
    linkStyle 11 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
    linkStyle 12 stroke:#bf842c,stroke-width:2.5px
    linkStyle 13 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
    linkStyle 14 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
    linkStyle 15 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
```

Photo bytes ready, current preview, formal App album inclusion and a system Photos copy are four separate facts. `savePhoto` includes the photo in the App album without requesting system-library permission. Existing bytes do not prove user retention; closing the preview session does not delete an included photo.

The settings album routes browse, import, export and delete through UI.album → VisionPerception authorization → the Camera.performAlbum Tool. Original reads, thumbnails and mutations have separate bounds; imports retain per-item successes. The root owns admitted changes across navigation and joins them at shutdown. System export and album deletion follow the album UI's authorized flow.

The Home album window uses the same collected media IDs. Assistant can page through Album.list and issue Album commands through the loaded Actions interface. The browser retains its selection while minimized and pauses playback. Closing it releases the window session. [Album execution](Actions/Tree/Album/README.md) · [Album presentation](UI/Album/README.md)

System export waits for the actual Photos transaction. Denied permission or write failure preserves the App original. Each explicit click creates a copy without automatic export, retry or synchronization. App deletion commits the logical record before file cleanup and retains recovery evidence; system copies remain independent. Live model media reads retain source/session/input ownership and bounded image preparation. Historical Prompt images come exclusively from captured request logs and disappear when those logs are cleared. See [Camera album](Actions/Tree/Camera/README.md), [UI Settings](UI/Settings/README.md), [Media](Storage/Database/MediaFiles/README.md) and [Platform Vision](PlatformKit/Vision/README.md).

The [Album Actions](Actions/Tree/Album/README.md) list collected MediaStore records by kind and accept a stable media ID. The [Album window](UI/Album/README.md) owns the selected image or local video player and acknowledges display or playback.

#### Recording, microphone handoff and media completion

VisionPerception maps typed UI settings, countdown, recording and disposition requests to Camera Tools and calls Actions directly. Assistant reads Camera State and selects from the mounted capture, recording and background vision Actions. CameraCoordinator keeps photo/video demand independent of background Vision; both consume the same PlatformKit camera session and immutable preview. UI's file player and window activity labels are presentation-only.

openCamera and takePhoto are independent Actions: opening/restoring the unique window waits for ready preview without capturing; takePhoto requires the visible ready camera and accepts a per-shot countdown override. Agents may emit both in one response, and the Actions Shell orders them on the Camera Channel without an intermediate model continuation after open. Capture rechecks business readiness and returns actual media evidence; failures never cause implicit opening or retry. startRecording retains its internal canonical open composition with stop-on-failure. Generic scheduled Action failures advance later eligible work; successful composition child reports preserve the final business value at the local execution boundary.

Before recording, Actions prepares video mode with flash off, preserving lens, zoom and photo delay and applying any per-call duration limit. A configuration failure joins rollback before reporting the failed start. Actions then blocks new voice audio playback, joins VoiceSessionCoordinator's microphone pause and full native audio-owner release, and retains the prior listening generation. AppleCamera then reserves PlatformKit.Audio's native owner, adds microphone/movie output to its existing graph and waits for didStart. didFinish removes/releases native audio; Actions validates the temporary movie and samples frames before resuming valid foreground listening intent and offering save or ignore. Camera.startRecording returns the recording ID at native startup. The recording session holds the camera through finalization. Camera.takePhoto reports resourceBusy during that interval. Camera.stopRecording joins finalization and returns the ready receipt. Only saveVideo imports the original into the App album. Album playback uses a bounded local URL; system export joins a Photos transaction through VisionContainer. No movie is passed into model/history image decoding.

The recording owner survives minimized/hidden content; recording locks lens switching on both surfaces. Close stops/joins before media decisions; background stops/finalizes and preserves the pending clip without automatic foreground recording. Actual native recording facts belong to PlatformKit, business phase/settings to Actions, display/geometry to UI, and durable inclusion to Storage. Detailed limits/failures live in [Camera Actions](Actions/Tree/Camera/README.md), [Platform Vision](PlatformKit/Vision/README.md), [Listening](Actions/Tree/Speech/README.md) and [Media](Storage/Database/MediaFiles/README.md).

Camera opening awaits both native running and a fresh UI preview-geometry receipt before the composed capture step can run. Photo/movie execution rechecks that receipt at capture time and freezes the UI camera window’s sensor-to-interface angle and passes it to PlatformKit’s validated output connection. Perception retains independent gravity-upright frame coordinates; encoded photo metadata/movie transforms determine later media display. No Foundation dependency on UI or Actions is introduced.

### 15. Robot motion, hardware facts and control handoff

```mermaid
flowchart TB
    subgraph Interaction["UI"]
        UI["Typed device-control request"]:::ui
    end
    style Interaction fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    subgraph Cognition["AGENTS"]
        A["Assistant / VisionPerception /<br/>ApplicationControl"]:::agent
    end
    style Cognition fill:#f0eaff,stroke:#8261b5,color:#463065
    subgraph Coordination["GATEWAY"]
        G["Signal admission / endpoint grants"]:::gateway
    end
    style Coordination fill:#fff2d9,stroke:#bf842c,color:#694511
    subgraph Execution["ACTIONS"]
        Service["Shell resources &amp; handoff ·<br/>NexArm motion / tracking / validation"]:::action
        Facts["actions.robot · connection /<br/>control availability"]:::action
    end
    style Execution fill:#ffecef,stroke:#b86178,color:#6b2b3d
    subgraph PlatformOwner["PLATFORMKIT"]
        Native["Protocol I/O / USB / BLE /<br/>connection facts"]:::platform
    end
    style PlatformOwner fill:#eaf7ed,stroke:#56936a,color:#2c573a
    subgraph Hardware["DEVICE"]
        Device["Arm / servos"]:::neutral
    end
    style Hardware fill:#f4f5f8,stroke:#939bad,color:#414b60
    UI -->|"ApplicationControl<br/>input"| A
    A -->|"authorized motion /<br/>tracking call"| G
    G ==>|"forward motion request"| Service
    Service ==>|"typed native command"| Native
    Native ==>|"protocol write"| Device
    Device -->|"actual hardware<br/>feedback"| Native
    Native -->|"timestamp / connection<br/>generation"| Service
    Service -.->|"per-motor report /<br/>partial failure"| G
    G -.->|"correlated outcome"| A
    Service -->|"actual business facts"| Facts
    classDef action fill:#ffecef,stroke:#b86178,color:#6b2b3d
    classDef agent fill:#f0eaff,stroke:#8261b5,color:#463065
    classDef gateway fill:#fff2d9,stroke:#bf842c,color:#694511
    classDef neutral fill:#f4f5f8,stroke:#939bad,color:#414b60
    classDef platform fill:#eaf7ed,stroke:#56936a,color:#2c573a
    classDef ui fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    linkStyle 0 stroke:#5078b8,stroke-width:1.5px
    linkStyle 1 stroke:#5078b8,stroke-width:1.5px
    linkStyle 2 stroke:#bf842c,stroke-width:2.5px
    linkStyle 3 stroke:#bf842c,stroke-width:2.5px
    linkStyle 4 stroke:#bf842c,stroke-width:2.5px
    linkStyle 5 stroke:#3985a4,stroke-width:1.5px
    linkStyle 6 stroke:#3985a4,stroke-width:1.5px
    linkStyle 7 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
    linkStyle 8 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
    linkStyle 9 stroke:#3985a4,stroke-width:1.5px
```

Agents authorizes Assistant/VisionPerception/device-control intent; Actions Shell arbitrates opaque motor resource policy, and Actions owns motion targets, plans, resources and execution reports, and interprets manual/tracking commands and feedback. PlatformKit owns transport, protocol I/O, connection facts, device limits, feedback tolerances, position observations and travel-time estimates. Some decoded joint/pose caches remain Actions controller state; the platform does not own every servo state. Native motor receipts retain monotonic age and session identity, independently of business-owned targets.

VisionPerception publishes joint observations. NexArm derives finite motor targets when an Agent has enabled person following with NexArm.setTracking. An explicit movement takes motor ownership and invalidates the previous target. Following resumes only from a subsequent capture. PlatformKit validates register writes and position ranges before USB/BLE transmission. Runtime tracking does not switch servo mode or issue continuous velocity, and cancellation joins work without adding motion. Device position-mode configuration and hardware limits remain external prerequisites; see [NexArm SDK](PlatformKit/Connectivity/NexArm/README.md).

The Actions Shell joins old writers before transferring motor authority. Manual control and tracking share the resource permit across Channels. Actions evaluates arrival from observed position feedback. Not reached, timeout, feedback loss, disconnection and cancellation preserve distinct outcomes. Joined software stop does not establish physical spatial safety. The model-visible robot summary exposes actual connection/control availability. See [NexArm](Actions/Tree/NexArm/README.md) and [native protocol](PlatformKit/Connectivity/NexArm/README.md).

### 16. Bluetooth discovery, connection and recovery

```mermaid
sequenceDiagram
    box rgb(231,246,252) UI
    participant Caller as UI typed request
    end
    box rgb(240,234,255) Agents
    participant Agent as ApplicationControl
    end
    box rgb(255,242,217) Gateway
    participant Gate as Gateway
    end
    box rgb(255,236,239) Actions
    participant Owner as Actions device workflow
    end
    box rgb(234,247,237) Platform
    participant SDK as PlatformKit BLE
    end
    box rgb(250,243,228) Storage
    participant DB as Storage.devices
    end
    Caller->>Agent: original request identity
    Agent->>Gate: authorized control call
    Gate->>Owner: forward tool.call
    Owner->>SDK: scan / connect using actual ID
    SDK-->>Owner: discovery / connection / feedback
    Owner->>DB: confirmed selection / identity mapping
    Owner-->>Gate: tool.call.result with command outcome
    Gate-->>Agent: correlated outcome
    Agent-->>Caller: typed reply
```

ApplicationControl consumes typed device requests and invokes domain calls through its local execution port. Actions connection services use PlatformKit discovery and Storage device mappings. A scan returns nearby device IDs and names to the caller. ApplicationControl supplies live service snapshots and manual scan replies to UI. Connection admission is followed by independent observation of the native outcome. Connect uses a device ID from the current discovery list or an existing remembered selection. Actions records the confirmed selection after native connection. Control eligibility still depends on the live connection and feedback state.

Disconnection, feedback health, query isolation and recovery remain connection/domain state. Low-rate native observations reach their owners directly without periodic JSON fingerprints or repeated inference. PlatformKit owns native recovery classifications and budgets, and BLE shares transmission pacing and native backpressure across producers. Hardware failures retain their SDK types; Actions adapts them for presentation and execution results, owns device selection and coordinates the business lifecycle. Business policy decides control eligibility and required user intervention; a successful protocol write does not prove compatibility or motion. See [Connection](Actions/Tree/NexArm/README.md), [NexArm SDK](PlatformKit/Connectivity/NexArm/README.md) and [ApplicationControl](Agents/ApplicationControl/README.md).

### 17. Settings, Provider and model-resource workflows

```mermaid
flowchart TB
    subgraph Interaction["UI"]
        UI["Typed settings / resource<br/>request"]:::ui
        Present["Draft revision / resource<br/>presentation"]:::ui
    end
    style Interaction fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    subgraph Cognition["AGENTS"]
        A["ApplicationControl /<br/>root-owned observer"]:::agent
    end
    style Cognition fill:#f0eaff,stroke:#8261b5,color:#463065
    subgraph Coordination["GATEWAY"]
        G["Signal admission / forwarding"]:::gateway
    end
    style Coordination fill:#fff2d9,stroke:#bf842c,color:#694511
    subgraph Execution["ACTIONS"]
        X["Provider / ModelResources ·<br/>validate / apply / persist"]:::action
    end
    style Execution fill:#ffecef,stroke:#b86178,color:#6b2b3d
    subgraph Inference["MODELKIT"]
        M["Model capabilities /<br/>artifact lifecycle"]:::model
    end
    style Inference fill:#eeefff,stroke:#747bb8,color:#3c426d
    subgraph Persistence["STORAGE"]
        S["Settings / controlled files"]:::storage
    end
    style Persistence fill:#faf3e4,stroke:#a18a4e,color:#61512a
    UI -->|"original request<br/>identity"| A
    A -->|"authorized canonical<br/>call"| G
    G ==>|"forward registered call"| X
    X ==>|"apply provider / manage<br/>artifacts"| M
    X ==>|"actual persistence"| S
    M -->|"direct artifact<br/>revisions / transfer<br/>facts"| A
    X ==>|"identity-matched result<br/>presentation"| Present
    X -.->|"actual result / failure"| G
    G -.->|"correlated evidence"| A
    classDef action fill:#ffecef,stroke:#b86178,color:#6b2b3d
    classDef agent fill:#f0eaff,stroke:#8261b5,color:#463065
    classDef gateway fill:#fff2d9,stroke:#bf842c,color:#694511
    classDef model fill:#eeefff,stroke:#747bb8,color:#3c426d
    classDef storage fill:#faf3e4,stroke:#a18a4e,color:#61512a
    classDef ui fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    linkStyle 0 stroke:#5078b8,stroke-width:1.5px
    linkStyle 1 stroke:#5078b8,stroke-width:1.5px
    linkStyle 2 stroke:#bf842c,stroke-width:2.5px
    linkStyle 3 stroke:#bf842c,stroke-width:2.5px
    linkStyle 4 stroke:#bf842c,stroke-width:2.5px
    linkStyle 5 stroke:#3985a4,stroke-width:1.5px
    linkStyle 6 stroke:#bf842c,stroke-width:2.5px
    linkStyle 7 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
    linkStyle 8 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
```

First-run Welcome is composed by UI Root after settings restore confirms an empty Provider list. Its URL/key draft submits through the same settings request chain; Actions persists credentials and configuration, then UI opens independent Assistant/Writer model selection. Restore/save failures remain visible and cannot create a successful onboarding state. See [Settings](UI/Settings/README.md).

UI owns drafts, revisions and typed requests. ApplicationControl authorizes the settings calls. Actions validates and applies changes through injected model and persistence ports. Provider settings persist credential references, with the credential itself stored through the native credential adapter. Failures cannot become empty configuration, an undocumented old-model fallback or fabricated success. Primary and cleanup errors remain distinct.

Download, installation, preference selection and model residency are separate states. Opening a page does not start transfers; pages do not poll to drive downloads. Root observers coalesce artifact revisions and read real state. ModelKit owns its bundled catalog, disk layout, receipts and download implementations; Actions supplies only business preference and interaction policy. Removing an artifact first quiesces actual consumers; background URLSession completion belongs to the artifact owner. Actions also owns UI interaction workers and joins them during shutdown. See [ApplicationControl](Agents/ApplicationControl/README.md), [Provider](Actions/Tree/Settings/README.md), [ModelResources](Actions/Tree/Settings/README.md) and [Management](ModelKit/Support/Management/README.md).

Agent Models manages shared cloud Providers and local model downloads. ModelKit projects model identity, language capabilities and availability from its registry and artifact state. Actions applies the Assistant, Writer and Decision selection rules and projects typed candidates into UI. ApplicationControl submits settings intents directly to the Actions transaction owner. Writer requires tool-capable Chat, and Decision accepts native Decision or a compatible Chat binding. Selected models resolve through ModelKit by stable ID. Every dispatched Chat request carries the identity of its bound model plus optional execution evidence. Agents persists those values per invocation for history and projects the actual Decision identity to the runtime log. See [ModelKit](ModelKit/README.md#selectable-language-models-and-request-evidence), [Provider](Actions/Tree/Settings/README.md), [Settings](UI/Settings/README.md) and [Assistant Decision](Agents/Assistant/README.md#full-duplex-input-and-decision).

Speech settings apply saved model choices by capability. App composition supplies Speech.Detection with the detection settings it snapshots at capture. Speech settings expose continuous sound source localization and a bilingual interruption-keyword editor. The editor and Assistant use the same saved lexicon. The diagnostic tests successive phrases through an isolated capture until stopped. See [Voice models](UI/Settings/README.md#speech-models) and [keyword diagnostics](Agents/SpeechPerception/README.md#streaming-keyword-detection).

### 18. History, business records and restart behavior

```mermaid
flowchart TB
    subgraph Interaction["UI"]
        UI["Typed history request"]:::ui
        View["History projection /<br/>original typed reply"]:::ui
    end
    style Interaction fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    subgraph Cognition["AGENTS"]
        Decision["Real input / model request /<br/>response evidence"]:::agent
        P["ApplicationControl · Home and History input"]:::agent
        A["Memory · history mutations"]:::agent
    end
    style Cognition fill:#f0eaff,stroke:#8261b5,color:#463065
    subgraph Coordination["GATEWAY"]
        G["Signal admission / forwarding"]:::gateway
    end
    style Coordination fill:#fff2d9,stroke:#bf842c,color:#694511
    subgraph Execution["ACTIONS"]
        X["Query / mutation / archive /<br/>presentation"]:::action
        Title["Root-owned title worker"]:::action
    end
    style Execution fill:#ffecef,stroke:#b86178,color:#6b2b3d
    subgraph Persistence["STORAGE"]
        Store["Role-specific records /<br/>shared request logs"]:::storage
    end
    style Persistence fill:#faf3e4,stroke:#a18a4e,color:#61512a
    subgraph Inference["MODELKIT"]
        M["Title inference"]:::model
    end
    style Inference fill:#eeefff,stroke:#747bb8,color:#3c426d
    Decision ==>|"record actual boundary<br/>evidence"| Store
    UI --> P
    P -->|"typed full read"| X
    P -->|"interpreted mutation"| G
    G --> A
    A -->|"direct history call"| X
    X ==>|"read / commit mutation"| Store
    X ==>|"project real results"| View
    X -->|"archive schedules title<br/>job"| Title
    Title -->|"injected title<br/>generation"| M
    M -.->|"title / real inference<br/>failure"| Title
    Title ==>|"commit title or failure<br/>evidence"| Store
    X -.->|"actual operation<br/>outcome"| G
    G -.->|"correlated result"| A
    classDef action fill:#ffecef,stroke:#b86178,color:#6b2b3d
    classDef agent fill:#f0eaff,stroke:#8261b5,color:#463065
    classDef gateway fill:#fff2d9,stroke:#bf842c,color:#694511
    classDef model fill:#eeefff,stroke:#747bb8,color:#3c426d
    classDef storage fill:#faf3e4,stroke:#a18a4e,color:#61512a
    classDef ui fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    linkStyle 0 stroke:#bf842c,stroke-width:2.5px
    linkStyle 1 stroke:#5078b8,stroke-width:1.5px
    linkStyle 2 stroke:#5078b8,stroke-width:1.5px
    linkStyle 3 stroke:#bf842c,stroke-width:2.5px
    linkStyle 4 stroke:#bf842c,stroke-width:2.5px
    linkStyle 5 stroke:#bf842c,stroke-width:2.5px
    linkStyle 6 stroke:#5078b8,stroke-width:1.5px
    linkStyle 7 stroke:#747bb8,stroke-width:1.5px
    linkStyle 8 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
    linkStyle 9 stroke:#bf842c,stroke-width:2.5px
    linkStyle 10 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
    linkStyle 11 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
```

Agents records input, model context, response, calls, terminal evidence and usage at their respective boundaries. A business Message is committed at actual model dispatch. Generation and execution settlement update that record separately. UI summaries/pages are not the full model request, and private Agent context is not the database. Model-visible queries return bounded previews; UI full reads carry private typed results, without a global attachment table.

Agents bridges ModelKit’s neutral transport callback into the shared `model_request_log`, capturing actual application-level HTTP requests, responses/SSE, images and generation metadata; non-HTTP calls are marked local. Clearing logs removes Prompts, images and generation details while preserving business inputs, replies and tool results. Late callbacks cannot recreate cleared logs. Storage owns persistence without inference scheduling or Agent orchestration. See [request recording](Agents/Support/Chat/README.md) and [Database schema](Storage/Database/README.md).

ApplicationControl owns the History UI request and typed reads. Memory handles authenticated history mutations. Actions queries and updates the injected AssistantHistoryStore. The native history page renders returned snapshots and refreshes its data when the archive changes. Assistant records the selected State paths with the effective catalog snapshot for each request; Actions passes that evidence to UI without reading current State. The logged HTTP request can retain the full State facts and images actually sent to the provider. Clearing logs preserves those business selections; Assistant detail hides Prompts/Generation Meta and displays Logs cleared. Archive/delete waits for real commits. Root-owned title generation does not block a new conversation. Title computation and failure-record commit can fail together; cancellation does not undo an archive. Restart marks unfinished records interrupted without resuming native execution or replaying the last action.

| Data                                         | Owner and restart meaning                                                                                      |
| -------------------------------------------- | -------------------------------------------------------------------------------------------------------------- |
| Active Task, decisions and queues      | Private Agent memory; no guarantee of restoring execution.                                                     |
| Current model facts                          | Actual container memory, sampled per request; no persistent StorageState mirror.                               |
| PCM and temporary buffers                    | Bounded, action-owned streams and media sessions.                                              |
| Conversation, task, media and device records | Storage repositories with actual commit/recovery contracts.                                                    |
| Photos, settings and workspace files | Controlled Storage.files namespaces; pending/ready/compensation rather than cross-backend atomic transactions. |
| Model artifacts and download metadata | ModelKit-owned filesystem, receipts, transfer indexes and background transports; independent of Storage. |

Assistant settles model and keyword interruptions through the shared execution cleanup barrier. Storage retains completed function-token ranges assembled by Assistant, original generation text with any reserved marker removed, and the winning decision on the interrupted request. The Assistant also records an accepted keyword decision on the ASR final for the same capture generation and utterance when that final has text. Actions carries the input, batch and reply evidence to history presentation.

See [Memory](Agents/Memory/README.md), [History](Actions/Tree/History/README.md) and [Storage](Storage/README.md).

#### Runtime sessions and durable identities

[AgentRuntime](Agents/AgentRuntime.swift) generates one interactionSessionID during Agents startup, after Actions and Gateway are running. Actions installation accepts no caller session. ApplicationControl, Memory, VisionPerception, speech and the Assistant interaction reuse it. A new conversation rotates the stored dialog while the runtime can keep the same session. Rebuilding the runtime creates another session even when the stored dialog stays current. A single Agent replacement may reuse the session and receives a new registration incarnation. [AgentManager](Agents/Support/Core/Runtime/AgentManager.swift) validates that incarnation and any bound session.

| Identity or scope | Lifetime and use |
| --- | --- |
| Owner type and instance credential | [ManagedState](Actions/Support/Contracts/ManagedState.swift) keys an in-memory domain by concrete Swift metatype. Only the live registered instance holds its grant. Persistent task ownership uses the business name bound to that type at composition. |
| Context scope | A separate contextScope UUID groups private [AgentContextRepository](Agents/Support/Context/AgentContextRepository.swift) snapshots for this runtime. AgentContext.tasks tracks peer protocol work. AgentTask.list is the Actions-owned business projection. |
| Execution handle, input and round | AgentManager assigns one opaque execution handle per live producer and interaction. [ActionShell](Actions/Support/Contracts/ActionShell.swift) binds Channels and scheduled calls by handle. Agent callbacks reject retired mappings. Assistant uses the session for admission, interruption, peer sender bindings and cleanup. [AgentPromptRegistry](Agents/Support/Context/AgentPromptRegistry.swift) indexes revocable handles by session and role. A publication refers weakly to its original handle. System.prompt selection lives in the type domain. |
| Messages and delegations | [Gateway](Gateway/Input/SignalEvents.swift) filters subscriptions by session. [Peer dispatch](Agents/Support/Communication/AgentPeerOutput.swift) and [Writer](Agents/Writer/Input/WriterTaskInbox.swift) verify the sending session and delegation. Stored source_session_id helps validate replies, status queries and follow-ups. A new registration cannot inherit a live delegation from a previous process. |
| Native interaction and resources | Speech, Avatar, Camera, Vision, NexArm and Settings validate current interaction, capture, request or scan lifetimes. [Editor access](Agents/Support/Execution/ExecutionProjections.swift) keeps Assistant workspace selection, tabs and drafts under one stable identity until Actions releases its service. Writer uses a fixed editor ID with a separate grant. A workspace ID identifies persistent files. Vim uses the editor identity for access and an independent session for each live view. |
| Island activity | Each [Agent publisher](Agents/Support/AgentIslandPublication.swift) generates its own session. The [Island commands](Actions/Tree/UI/Island/IslandActivitiesCommands.swift) use the source and that session to guard updates and termination. The activity ID and revision identify the displayed item and order changes. The native presentation generation has a separate lifetime. |
| Media and diagnostics | Camera owns temporary images, recording metadata and frames across interactions. [MediaStore](Storage/Database/MediaFiles/MediaStore.swift) persists only explicit album imports and saves. Listening records, signal evidence and execution logs retain provenance. The remaining database session fields are agent_messages.source_session_id and listening_dialogs.session_id. Request IDs identify submitted history images. |
| Conversation and task | Dialog ID identifies the conversation. Request IDs anchor task boundaries across restarts. A new conversation explicitly cancels the Assistant task. AgentTask membership, recovery and presentation ignore the runtime session. |

#### Agent-owned tasks, delegated records and artifacts

Assistant Shell calls and Writer Tools authenticate independently and invoke the same AgentTask Node. The caller checks workflow eligibility before dispatch. The Node validates the registered type and execution context and persists the change before updating its owner State. Storage keeps one agent_tasks table for all roles. Peer scope IDs correlate send and its replies. They never identify a row in agent_tasks. A partial unique index permits one running task per stable business owner. Assistant recovers that row into private State at Actions startup. A terminal operation checks both owner and task ID. Terminal records preserve the ordered requirements, timestamps and a completion summary, cancellation reason or failure reason. Writer request scopes retain execution and retirement metadata independently of task history.

Assistant and Writer persist original model requests at dispatch. Assistant reads a bounded chronological history. Task changes preserve these messages. The Assistant history page looks up shared tasks by their opening and closing model requests. It annotates the original rows within the displayed conversation across runtime restarts without changing prompt input or message order. Writer shows received agent messages and their management calls separately. Each workspace lists only requests within its declared Writer tasks.

Writer uses its own WriterExecutionRepository and WriterMessageRepository, with WriterRecordStore/WriterHistoryStore owning its private history. Runtime history is scoped to the delegation. Writer projects task blocks inside each workspace’s message list. The opening model request links the shared task to an execution even when forced settlement has no closing call. Workspace metadata has no task membership or results. Database message keys define ordering, while revision is a state version. A later delegation may reuse the same workspace while retaining separate execution history. Deleting the requesting Assistant dialog clears provenance without deleting the Writer workspace. App composes Writer's records interface and Actions' preview/export interface for Settings. Model timing flows through ModelKit → role history → Storage evidence → UI detail; Writer projects workspace start/update timestamps, request counts and operation summaries, while UI renders neutral values. Writer projects request overview, the current input, verified prior tool references, model output and host finalization through its Settings detail interface. The business sections survive request-log deletion, which clears prompt and generation diagnostics. Full persisted request/tool evidence is distinct from the Agent's selected model context. See [Writer history](Agents/Writer/README.md#model-request-recording).

Writer source lives in the current `writer/workspace_N` filesystem directory; SQLite indexes current files without retaining source bodies or workspace versions. StorageDatabase coordinates sandbox primitives and SQL leases, Actions owns validation and export in Editor and rendering in Web, and Agents owns creative decisions. See [workspace storage](Storage/Database/WriterWorkspaces/README.md) and [Editor](Actions/Tree/Editor/README.md).

On restart, Writer marks any leftover `running`/`cancelling` execution `interrupted` and releases unfinished retirements, without republishing reports, replaying creative work or reopening old execution permissions. The report publication policy belongs to [Writer](Agents/Writer/README.md#delegation-and-scene-lifecycle), not generic Gateway transport. Before publishing repositories, Storage prepares the current schema. The [database lifecycle](Storage/Database/README.md) defines schema migration and message recovery. Agents uses communication and execution ports. Actions preserves running Assistant work through shutdown and retires interrupted Writer work separately. See [SQLite lifecycle](Storage/Database/README.md).

### 19. Model lifecycle and inference boundaries

```mermaid
flowchart TB
    subgraph Consumers["CONSUMERS"]
        Caller["Agent cognition / Actions<br/>business owner"]:::neutral
    end
    style Consumers fill:#f4f5f8,stroke:#939bad,color:#414b60
    subgraph Inference["MODELKIT"]
        Capability["Typed inference capability"]:::model
        Manager["Instance-local management /<br/>loading / residency"]:::model
        Provider["Cloud or local provider"]:::model
        Backend["Responses / CoreAI / CoreML<br/>/ engine"]:::model
        Ports["Editor / ModelKit-owned<br/>disk storage and download transports"]:::model
    end
    style Inference fill:#eeefff,stroke:#747bb8,color:#3c426d
    subgraph Host["APP"]
        App["ModelContainer lifecycle"]:::host
    end
    style Host fill:#eaf2ff,stroke:#5078b8,color:#203b64
    Caller -->|"typed request"| Capability
    Capability -->|"inference admission"| Manager
    Manager ==>|"selected implementation"| Provider
    Provider ==>|"actual inference"| Backend
    Backend -.->|"native output / failure"| Provider
    Provider -.->|"typed events / usage / failure"| Capability
    Capability -.->|"stream / outcome"| Caller
    App -.->|"start / invalidate /<br/>stop"| Manager
    Ports -->|"owner-defined resource<br/>interfaces"| Manager
    classDef host fill:#eaf2ff,stroke:#5078b8,color:#203b64
    classDef model fill:#eeefff,stroke:#747bb8,color:#3c426d
    classDef neutral fill:#f4f5f8,stroke:#939bad,color:#414b60
    linkStyle 0 stroke:#747bb8,stroke-width:1.5px
    linkStyle 1 stroke:#5078b8,stroke-width:1.5px
    linkStyle 2 stroke:#bf842c,stroke-width:2.5px
    linkStyle 3 stroke:#bf842c,stroke-width:2.5px
    linkStyle 4,5,6 stroke:#438463,stroke-width:1.5px,stroke-dasharray:2 3
    linkStyle 7 stroke:#738299,stroke-width:1.5px,stroke-dasharray:7 4
    linkStyle 8 stroke:#5078b8,stroke-width:1.5px
```

ModelContainer's four capabilities share instance-local management. Preparation, actual loading, inference admission, release and shutdown have distinct meanings. Explicit ModelKit suspension closes inference and joins active tasks; ordinary scene hiding does not request that suspension. Weight residency does not prove device/page readiness. ApplicationControl publishes model preparation through a dedicated UI.Island activity. AssistantExecutionSession publishes inference activity directly through its own Island slot.

Agents owns the original request, history selection and decision catalog. Providers own tokenization, context fitting, streaming decode and neutral failures, and may trim/reject context under their contract. Gemma-specific handling remains inside [ModelKit](ModelKit/README.md); cloud prompt experiments do not establish local-model acceptance.

The cloud adapter encodes declared Responses contracts and validates terminal events and call identity. Agents resolves complete native calls and validates them against the active catalog. Inference failures propagate to the owning Agent, which decides recovery under its role policy. See [OpenAI adapter](ModelKit/Language/LLM/OpenAI/README.md).

ModelKit owns Chat execution and resource concurrency. Agents retain fixed model selections and request sessions; configured cloud clients are shared with independent sessions, while local LLM requests use a root-owned bounded FIFO with explicit overflow and joined cancellation. The Responses adapter backpressures streamed deltas without a cumulative generation-size ceiling. These mechanisms do not choose business retries: Writer's private recovery owns retry decisions and actual failure observations, while uncertain commits and cleanup failures stop without replay. See [ModelKit](ModelKit/README.md), [Responses adapter](ModelKit/Language/LLM/OpenAI/README.md) and [Writer recovery](Agents/Writer/README.md#bounded-recovery).

#### Model artifact architecture selection

Default ModelKit assembly resolves optional artifact catalog architecture variants before acquisition; native architecture discovery stays inside ModelKit providers/backends. ModelKitRuntime bundles the single declarative catalog and its parser from [Support/Config](ModelKit/Support/Config/README.md); ModelKitDefaults composes its own disk storage and Hub downloader. The selected source revision and required-file set flow together into download, installation receipts and resource loading. Source packages remain available for architectures without a compiled variant. See [ModelKit management](ModelKit/Support/Management/README.md).

### 20. Diagnostics, UI presentation and native rendering

```mermaid
flowchart TB
    subgraph Sources["FAILURE SOURCES"]
        Failure["Native module / execution /<br/>delivery failures"]:::neutral
    end
    style Sources fill:#f4f5f8,stroke:#939bad,color:#414b60
    subgraph Host["APP"]
        App["Preserve original error /<br/>module identity"]:::host
        Channel["Retained<br/>ContainerFailureChannel"]:::host
        Bootstrap["Bootstrap failure before<br/>roles"]:::host
    end
    style Host fill:#eaf2ff,stroke:#5078b8,color:#203b64
    subgraph Cognition["AGENTS"]
        A["ApplicationControl<br/>classification / authorized<br/>output"]:::agent
    end
    style Cognition fill:#f0eaff,stroke:#8261b5,color:#463065
    subgraph Coordination["GATEWAY"]
        G["Signal admission / forwarding"]:::gateway
    end
    style Coordination fill:#fff2d9,stroke:#bf842c,color:#694511
    subgraph Execution["ACTIONS"]
        X["Shell · conversation /<br/>state functions"]:::action
    end
    style Execution fill:#ffecef,stroke:#b86178,color:#6b2b3d
    subgraph Display["UI"]
        UI["Identity-matched<br/>presentation / native<br/>rendering"]:::ui
    end
    style Display fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    Failure -->|"original structured<br/>error"| App
    App -->|"bounded retained<br/>evidence"| Channel
    Channel -->|"diagnostic delivery"| A
    A -->|"runtime issue and<br/>optional toast"| UI
    A -->|"authorized state<br/>presentation call"| G
    G ==>|"forward registered call"| X
    X ==>|"public UI presentation<br/>capability"| UI
    Bootstrap -->|"App-bound bootstrap<br/>fallback"| UI
    classDef action fill:#ffecef,stroke:#b86178,color:#6b2b3d
    classDef agent fill:#f0eaff,stroke:#8261b5,color:#463065
    classDef gateway fill:#fff2d9,stroke:#bf842c,color:#694511
    classDef host fill:#eaf2ff,stroke:#5078b8,color:#203b64
    classDef neutral fill:#f4f5f8,stroke:#939bad,color:#414b60
    classDef ui fill:#e7f6fc,stroke:#3985a4,color:#1f4c60
    linkStyle 0 stroke:#3985a4,stroke-width:1.5px
    linkStyle 1 stroke:#5078b8,stroke-width:1.5px
    linkStyle 2 stroke:#3985a4,stroke-width:1.5px
    linkStyle 3 stroke:#5078b8,stroke-width:1.5px
    linkStyle 4 stroke:#bf842c,stroke-width:2.5px
    linkStyle 5 stroke:#bf842c,stroke-width:2.5px
    linkStyle 6 stroke:#3985a4,stroke-width:1.5px
    linkStyle 7 stroke:#5078b8,stroke-width:1.5px
```

Foundations report their own native Failure types without business wording, Signals or automatic recovery. App preserves original errors and source identity in its bounded ContainerFailureChannel. ApplicationControl classifies the passive failure evidence and sends runtime issues and eligible Toasts through injected UI ports. Authorized device and model presentation calls use the business execution path. Bootstrap failure has an App-owned fallback before roles are available. Reporting failure does not recursively generate more failures.

Runtime log language is supplied by App composition to execution snapshot projection and by AgentRuntime to cognitive log observations. Agents resolves app-owned copy through UI.AppLanguage while retaining raw execution evidence. No language state or UI dependency enters AgentCore; see [Support presentation](Agents/Support/README.md#state-configuration-and-localization).

Pure cancellation is distinct from real or mixed execution/cleanup failure; classification uses structured reports rather than error strings. Display filters do not cancel work or establish released resources. Agents supplies Task, Agent, Decision and Agent-owned control display values. App binds scheduler snapshots to the same UI-owned [RuntimeLog component](UI/Components/RuntimeLog/README.md). The Action tab combines the snapshots with Assistant's local control outcomes and displays a `Control` label on those rows.

While the State tab is open, Agents samples the Assistant session’s visible Actions States through the same scoped readers used for prompts. The [runtime log](UI/Components/RuntimeLog/README.md) receives current facts and attached image bytes in memory. Inspection leaves prompt selection and request history unchanged.

UI presentation admission differs from native completion. Finite expressions await their presentation/restoration; persistent base state acknowledges admission. Metal owns window/layer/GPU completion. Photo disappearance/display receipts retain media and generation identity. Updating a UI field cannot prove GPU or physical completion. See [UI](UI/README.md), [ApplicationControl](Agents/ApplicationControl/README.md) and [runtime presentation](Actions/Tree/UI/README.md).

#### Shared in-app and system Island presentation

Each Agent owns its presentation intent and calls internal UI presentation Tools through the producer-bound execution adapter. Writer and Assistant own their task islands; Assistant separately owns inference waiting. SpeechPerception owns listening/recognition and captions. Assistant owns synthesis and actual playback presentation through its speech subcomponent; Actions' player returns joined start/end facts through an App-bound neutral callback, without a peer-Agent delegation or UI-state observer. Actions.Camera publishes capture activity to its own Island slot from the same activity state used by the window and Camera.presentation. ApplicationControl presents connection updates and model preparation in separate activities. The Island renders model preparation and Assistant inference activity while the face follows its normal expression path. Shared AgentIslandPublication owns only bounded delivery/retry and cleanup, not role policy. Actions executes validated calls, while UI owns arbitration, layout, animation and ActivityKit. Playback spectra use a dedicated data port without Action/ActivityKit updates per frame. System submission failure does not erase local content; iOS controls actual system display.

The producer-bound internal completion port returns the result of an installed native Tool directly from Actions. Role code decides whether to use that outcome as cognitive input.

Only explicitly model-generated calls can contribute execution observations to ReACT. The Assistant-owned chat worker records origin per invocation: natural-text speech/caption expansion and code-owned lifecycle/waiting calls are runtime work even when a model can explicitly call the same function. Their successful values, failures and exceptions are handled internally; they may join completion barriers and retain diagnostic evidence but never become model observations or independently request another inference. Unmatched Tool feedback cannot become a fresh Chat input.

Detail activity and live status are selected independently, preserving the user's detail expansion preference while the top indicators change. UI owns layout, animation, thumbnail resources and bounded display admission. Measured spectrum updates remain local presentation data rather than per-frame Actions or ActivityKit submissions. See [Island component](UI/Components/Island/README.md) for these contracts and [Actions Runtime](Actions/Tree/UI/README.md) for validated execution and producer ownership.

The Assistant briefly expands its in-app Island after completing an interruption. See [Decision feedback](Agents/Assistant/README.md#full-duplex-input-and-decision).

Scene inactivity unmounts local rendering while retaining current activity facts for system presentation. Full root invalidation clears local generations and publishes paused system state; stop joins cleanup. System Island taps restore the existing scene without a navigation destination or device operation. App's native termination callback requests bounded best-effort ActivityKit cleanup; iOS may terminate without that callback, so stale presentation and next-start cleanup cannot guarantee immediate removal. Island presentation does not own Task completion or background device lifetime.

For the in-app system status strip, PlatformKit owns native network/battery facts, App adapts them into UI-owned read-only values, and the Island component controls reads and layout while mounted. UI Root hides/restores the native status bar from actual mount state. Actions and Agents do not modify system status; UI and PlatformKit remain independent foundations. See [composition adapter](App/Composition/README.md) and [Island status](UI/Components/Island/README.md).

### 21. Cross-module cancellation, pressure and completion

```mermaid
sequenceDiagram
    box rgb(234,242,255) App · Lifecycle owner
        participant App as Application lifecycle
    end
    box rgb(240,234,255) Agents · Cognitive work
        participant A as AgentContainer
    end
    box rgb(255,242,217) Gateway · Signal channel
        participant G as GatewayContainer
    end
    box rgb(255,236,239) Actions · Shell and business work
        participant X as ActionsContainer
    end
    box rgb(234,247,237) Foundations · Native capabilities
        participant F as Owned capability services
    end
    App->>A: close requests / stop and join roles
    A->>X: cancel owned scopes through injected management port
    X->>F: request and join required native cleanup
    F-->>X: cleanup result or retained failure
    opt Terminal for a still-bound caller
        X-->>A: return terminal outcome directly to the bound caller incarnation
    end
    X-->>A: scope cancellation returns through management port
    A-->>App: cognitive shutdown settled
    App->>G: close admission / stop Signal transport
    G-->>App: transport and Signal delivery joined
    App->>X: stop Shell (scheduling, resources, delivery) and remaining work
    X-->>App: joined cleanup or structured failure
    App->>App: release execution bindings
    App->>F: stop foundation roots in reverse dependency order
```

Assistant interruption stops the current round and retains its active Task. Closing releases session-scoped work and its Actions mount. Resumption uses current state and retained records without replaying effects. Actor isolation, a cancellation flag or a deadline cannot prove another owner has finished. Every queue/slot has an owner-defined bound and explicit rejection, backpressure or latest-value replacement policy.

Agents owns the mapping from Tasks, rounds and inputs to opaque execution scopes. Actions isolates scheduling and batch settlement by execution handle. Agents closes new cognitive work and explicitly cancels its scopes. Gateway joins transport and Signal delivery and closes its admission. Actions then joins direct/scheduled execution, result delivery and remaining business/native work through its Shell; only then does App release execution bindings and stop foundations. Failed startup rolls back completed stages while preserving both primary and cleanup failures.

UI, PlatformKit and ModelKit runtime `stopped` flags describe their admission fences. `cleanupJoined` separately records successful joined shutdown; neither flag establishes physical-device completion or safety.

| Boundary                  | Completion establishes                    | It does not establish                             |
| ------------------------- | ----------------------------------------- | ------------------------------------------------- |
| Request/message admission | Acceptance or explicit rejection          | Business completion or another inference round    |
| Path/UI update            | Identity-matched state commit             | Loaded data or displayed GPU frame                |
| Model operation           | Adapter completion or joined cancellation | Device completion                                 |
| Action/Tool               | Declared business completion and report   | Successful delivery or cognitive consumption      |
| Playback                  | Actual native drain and handle release    | Sound at synthesis admission                      |
| File/database publication | Real commit or explicit partial outcome   | Cross-backend atomicity or Photos synchronization |
| Resource/session stop     | Joined owned work and cleanup             | Cooperative hardware stop or spatial safety       |

Independent fences include UI generation, capture generation, execution handle, Agent interaction, input/round, Agent Task grants, Camera cache lifetime, resource lease/permit, settings revision and paging tickets. One fence cannot substitute for another; replacement owners cannot inherit stale writes. See [Input](Gateway/Input/README.md), [Scheduling](Actions/Support/Shell/README.md#scheduling), [Resources](Actions/Support/Execution/README.md#resources), [Results](Actions/Support/Shell/README.md#results-and-feedback) and [Context](Agents/Support/Context/README.md).

#### Scene visibility versus execution lifetime

Ordinary scene hiding stops/joins visible rendering and vision intake while preserving Assistant and Writer inference, files and messages. Actions retains bounded latest project snapshots; foreground restoration runs in one Actions-owned task and reads current state under the project lock. Explicitly closed or minimized windows retain their state. Preview restore failures are reported at the affected window, and scene admission continues. Background full rendering returns deferred validation evidence, so saving and visual verification remain separate. Explicit root suspension, replacement and stop still cancel and join owned work. iOS process suspension does not imply application-requested cancellation and does not guarantee unlimited background CPU. See [App composition](App/Composition/README.md), [Agents lifecycle](Agents/README.md#lifetime-inputs-and-failures), [Editor snapshots](Actions/Tree/Editor/README.md#window-titles-subtitles-and-background-snapshots) and [Writer scene policy](Agents/Writer/README.md#delegation-and-scene-lifecycle).

App requests iOS continued processing for eligible Writer segments while the scene is active. When iOS grants time, Writer continues its existing model and file loop across scene loss. A native expiration is scoped to that segment and joins Writer cleanup before retiring the run. Terminal work and waiting for user input release the native task. See [Writer scene policy](Agents/Writer/README.md#delegation-and-scene-lifecycle).

### 22. End-to-end scenario map

| Scenario | Workflow | Completion boundary |
| --- | --- | --- |
| Album and settings | [UI execution](#3-ui-requests-and-shared-business-execution) · [Photo and album](#14-photovideo-capture-app-album-and-system-export) · [Provider settings](#17-settings-provider-and-model-resource-workflows) | Page path, business reply and media commit have separate receipts. |
| Voice conversation | [ASR](#11-listening-asr-and-sound-source-observations) · [TTS](#12-reply-synthesis-playback-and-listening-restoration) · [Full duplex](#assistant-full-duplex-interaction) | Assistant admits keyword or Decision interruption. The 64-window boundary and confirmed cleanup govern continuation dispatch. |
| Tool or Action execution | [Execution and feedback](#action-lifecycle-responsibilities) · [Channel ordering](#9-channel-ordering-wait-and-resource-ownership) | The original role incarnation receives the terminal in process. |
| Expression and speech sequence | [Function Tokens](#8-function-token-and-action-call-protocol) · [Channel and wait](#9-channel-ordering-wait-and-resource-ownership) | The source root Channel joins the group at its closing tag before dispatching the next Action. |
| Vision and tracking | [Camera and vision](#13-camera-preview-vision-and-tracking) · [Robot motion](#15-robot-motion-hardware-facts-and-control-handoff) | Pose freshness and motor authority gate effects. Observed feedback determines motion completion. |
| Device or module change | [Bluetooth](#16-bluetooth-discovery-connection-and-recovery) · [Diagnostics](#20-diagnostics-ui-presentation-and-native-rendering) | Native facts and failures reach their owners and UI projections. |
| Agent collaboration | [Assistant delegation](#assistant-agent-delegation) · [Writer records](#agent-owned-tasks-delegated-records-and-artifacts) | Inbox admission, task acceptance and terminal notification are distinct. |
| Navigation and inactivity | [Navigation](#4-page-navigation-and-visible-page-context) · [Scene lifetime](#scene-visibility-versus-execution-lifetime) | Page acknowledgment and device cleanup follow their own owners. |

Automated checks, iOS builds, real-model samples, native UI and physical-device acceptance are separate evidence categories maintained in [validation](../docs/validation/README.md). Requirements and decisions live in [requirements](../docs/requirements/README.md) and [ADR](../docs/adr/README.md); historical design rationale lives in [documentation history](../docs/history/Documentation-History.md).
