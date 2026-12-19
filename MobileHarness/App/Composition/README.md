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
| ActionServiceAdapters | Narrow camera, device, voice, detection and resource-run adapters. AppVoiceLifecycle forwards session creation and startup to Speech without exposing its PCM store. |
| ModuleRegistration | Public lifecycle bindings and explicit startup/rollback/stop graph. |
| MemoryPressureRelay | Owns the single subscription to the PlatformKit memory-warning listener and calls ModelContainer.handleMemoryPressure once per delivered warning; compiled as AppStorage so it is testable. |
| AppComposition | Services lifetime, bootstrap, retry and scope replacement. |
| ApplicationPresentation | UI application/session interfaces, startup Settings and History destinations for conversations and Writer workspaces, injected Assistant conversation and Writer workspace destinations, Actions-backed Writer export and role-specific request ports. |

App injects the configured ActionsContainer into AgentContainer. The Agents runtime binds local execution and direct feedback, preserving the originating role incarnation. Gateway capabilities bind peer communication. Foundation aliases refer to the same owning roots. Services retains ActionsContainer, GatewayContainer and AgentContainer independently. ActionsContainer owns the lifetime of its ActionsBusinessAssembly helper. Each Actions Node declares its capability paths.

## Wiring and order

ApplicationActionAssembly supplies the task repository and the Assistant and Writer metatypes to ActionsDependencies. The repository must share the Writer execution, messaging and conversation database scope. AgentRepositories carries no task port. Actions restores pending Assistant work before model calls and settles interrupted Writer delegations separately. Unfinished Assistant work remains available on the next launch.

ApplicationActionAssembly supplies platform and model capabilities to ActionsBusinessAssembly. Camera starts live Vision within Actions. ServiceFactories binds Agents to Actions without a native camera or pose model callback.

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

Diagnostics precedes foundations. Thin arrows are readiness dependencies and thick arrows emphasize the business-root readiness chain. ModuleRegistration.actionServices groups the foundations, executionBindings and Actions. App supplies a shared Assistant history store and failure sink. Maintenance and title callbacks resolve their weak host only when invoked. Actions installs and opens the catalog independently of any interaction session. Gateway configures and starts next. Only Agents startup consumes the pending host interfaces, creates the interaction, validates role coverage and connects the transport. The binding is single-use. Rollback drops unconsumed references after joining execution cleanup.

Stop reverses dependencies and retains ports through Agent, Gateway and Actions cleanup. The Gateway step handles its own rollback. Only the full lifecycle releases Agent bindings after Actions drains. Standalone shutdown leaves Gateway cold. Binding rollback also stops a cold or configured Actions root if startup never reached its own node. An already stopped root is not stopped again. Every root owns and joins its own tasks; App does not inspect another module's worker registry.

The voice adapter binds reply cancellation, error conversion and diagnostic connections. The cancellation closure resolves its interaction inside Agents. Speech handles playback reservation and activity internally.

## Foreground, replacement and errors

Initial startup requires an active Scene. Once running, model/platform/UI/Actions/Gateway/Agents declare background continuity: scene loss keeps voice, inference and accepted business work alive while UI detaches local surfaces and Actions/Agents stop camera, tracking and foreground device work. Actions resumes scene admission separately from its owned artifact preview restoration. Window recovery diagnostics belong to Actions rather than the root preparation state. Full invalidation remains reserved for startup rollback, replacement and root shutdown. A successfully rolled-back startup interrupted by system inactivity waits for active before replacing its scope. One replacement task coalesces events; cleanup failure retains the old scope/error and prevents duplicate native owners.

Background URLSession completion can use the same model/storage scope before foreground startup. Replacement joins those roots even if they never reached the graph's started set. No camera/audio/UI inference is started by background restoration.

ApplicationContainer projects each module's structured Failure, including ActionsFailure and GatewayFailure, into the existing diagnostic channel while preserving original errors. ModuleRegistration normalizes only pure cancellation after recording evidence; mixed cleanup errors remain failures. App supplies bootstrap failure before roles can present diagnostics. App binds the main Actions Shell scheduler to [RuntimeLog](../../UI/Components/RuntimeLog/README.md) with a newest-one snapshot buffer and joins that consumer when execution bindings stop.

ForegroundPreparation runs behind the foreground and visible-home barriers. ApplicationActionAssembly resolves named ModelKit handles from the confirmed selections and forwards real preparation activity to the home projection and Agents. See [Lifecycle](../Lifecycle/README.md) and [overall flows](../../README.md).

## Native State capability binding

ApplicationActionAssembly injects NativeDeviceCapabilities, existing GUI owners and DiagnosticsSources into Actions. It converts typed native usage values into Actions-owned fact values; Node paths, schemas, documentation and context rendering stay in the App package. Diagnostic callbacks weakly capture external roots and reject missing owners. Agents consumes only the bound Actions tree. Startup and reverse cleanup retain their existing dependency order.

## Observation and query composition

AppComposition forwards scene visibility through the application lifecycle. AgentContainer applies the running roles’ scene policies.

App reports scene and model preparation to Agents. Roles read installed State through Actions, and Actions provides mounted context for model requests. UI owns native navigation and page presentation. App presentation reads those ports directly and receives Writer export from the Actions business binding. Business queries stay with their owning Actions App.

## Internal state inspection

There is no cross-module State registry or generic module inspection protocol. Foundation usage/statistics APIs remain useful to host code without becoming context producers. Diagnostics exposes selected operational observations through ordinary annotated States in Actions. Private Agent variables are not part of that surface.
