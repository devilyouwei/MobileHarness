# App — Application host and composition root

[Development guide](AGENTS.md)

## Responsibilities and direct interfaces

App creates and retains the unique scoped roots, injects narrow public interfaces, connects scene/system callbacks, and governs startup, foreground transitions, joined shutdown, rollback and replacement. It does not interpret business intent, consume business requests, encode Signals or register individual functions.

| Neighbor | Public relationship |
| --- | --- |
| iOS / Scene | Activity changes and background URLSession callbacks. |
| Storage, ModelKit, PlatformKit, UI | One root per scope; aliases reference owning root capabilities. |
| Actions | One ActionsContainer with public host capabilities and execution/catalog ports; its business assembly is private. |
| Gateway | One GatewayContainer supplies transport, admission and isolated observation ports. |
| Agents | One AgentContainer receiving Gateway ports, immutable metadata and neutral host collaboration ports. |
| AppLifecycle | Generic ManagedService graph, preparation, rollback and foreground barriers. |

## Upstream and downstream

```mermaid
flowchart TB
    OS["iOS · scene and background callbacks"] --> App["App · composition and lifecycle"]
    App <-.->|roots, ports and readiness| Foundation["UI · PlatformKit · ModelKit · Storage"]
    App <-.->|bindings, lifecycle and cleanup| Business["Agents · Gateway · Actions"]
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Internal structure

[Composition](Composition/README.md) owns registration, factories, public adapters and lifecycle installation. [Lifecycle](Lifecycle/README.md) owns the generic graph and preparation/system callback mechanisms. MobileHarnessApp mounts UI.ApplicationRootView and forwards Scene state. ApplicationPresentation composes existing UI/role interfaces; pages do not own module work.

ServiceFactories creates roots and thin adapters. Actions constructs domain services and business functions; Agents constructs cognitive roles and policy. App binds task storage and the concrete Assistant and Writer types to Actions. Agents receives the installed execution and perception interfaces. Domains, modules and functions have no App registrations or peer containers.

## Internal flow

```mermaid
flowchart TB
    Host["MobileHarnessApp / system delegate"] --> Composition["AppComposition · scoped services"]
    Composition --> Factories["ApplicationContainer / ServiceFactories"]
    Factories --> Registration["ModuleRegistration · roots and adapters"]
    Registration --> Life["ApplicationLifecycle · start, scene, stop"]
    Life --> Presentation["ApplicationPresentation"]
    Life --> Preparation["ForegroundPreparation"]
    Life -->|startup failure| Rollback["Joined rollback"]
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Lifecycle and failure

Construction is inert. Startup orders diagnostics → storage → model → platform → memoryPressure → ui → executionBindings → actions → gateway → agents → homePreparation. The foundation readiness edges do not create foundation compile dependencies. executionBindings installs the Actions catalog, execution services and host ports. Actions opens before Gateway and Agents. Agents validates role coverage during its own startup.

Shutdown reverses that order. Agents closes requests and joins roles; Gateway joins transport and Signal delivery; Actions joins scheduling, execution, result delivery and native/business work through its Shell; executionBindings finally unbinds. Startup failure rolls back the current node and completed stages while preserving original and cleanup failures. A failed cleanup prevents replacement.

Initial inactive waits for active. Synchronous invalidation closes admission before asynchronous pause. Rapid reactivation completes necessary suspension first. One replacement task coalesces retries and rechecks foreground state; there is no replay queue. Durable records/media remain independent from runtime work.

ForegroundPreparation is root-owned and active only for visible foreground home. It uses public readiness/preparation interfaces, independently of ordinary conversation waiting. Background artifact restoration may use the same model root before foreground startup; replacement still joins those owners. Native UI, real-model and physical-device evidence remains separate in [validation](../../docs/validation/README.md).

## System facts and context injection

The App owns the application.language preference independently of root replacement. System mode resolves the preferred language at launch and foreground entry. The resolved locale flows to native UI, Agent configuration and speech selection without replacing roots or drafts.

Composition injects NativeDeviceCapabilities into Actions' Device app and the existing native UI into app-owned observation Nodes. ApplicationActionAssembly binds narrow typed diagnostic closures to ModelKit usage, Storage/Gateway statistics, root lifecycle flags and role activity. The public DiagnosticsSources contract belongs to Actions. App converts values and holds weak root references; it neither defines State schemas nor assembles prompt context. Missing diagnostic owners fail explicitly.

## Actions context binding

Live Vision connects capture and pose inference inside Actions. App supplies dependencies at composition time and keeps frame delivery out of the host.

Actions owns the only public State tree. App injects the configured ActionsContainer into Agents. AgentPromptRegistry shares the installed CapabilityTree with Writer, owns role selections and consumes the complete Actions text/media context. There is no ApplicationStateInspection registry and no seven-module State protocol.

ApplicationContainer retains the unique business root. Actions owns Camera previews and clears them on actual closure; App does not install media reset callbacks or cache preview bytes in Storage. Startup loading remains Agent configuration. See [Actions](../Actions/README.md) and [Composition](Composition/README.md).

## Responsibility boundaries

The voice lifecycle adapter forwards the same Actions SpeechReplySession to playback that the Assistant uses for preparation. App binds the reporting and native service ports. Speech owns transient PCM and recognition resources, while Storage supplies saved audio files and persistent preferences.

ApplicationPresentation.prepare requires AppComposition bootstrap; it never starts a module independently. SpeechPerception publishes a complete session presentation capability with stable identity; App adapts it to UI interfaces without reconstructing readiness from optional fields.

Agents declares foreground model requirements. ModelKit returns preparation steps with native readiness and warmup semantics. App owns activation by scene/home visibility, interaction gating, the generic preparation worker and structural UI-state adaptation. The Actions Shell owns execution resource admission and leases. The role's execution port submits the invocation and returns its result. Model error publication classification belongs to Agents' failure channel, while App injects error sinks and structurally projects module errors.

The failure journal remains with its existing owner; diagnostic reads do not repair business state.

App forwards scene changes to the existing UI island. A Live Activity link activates the scene and preserves navigation. The widget target shares the activity attributes. On process termination the delegate invokes UI's bounded cleanup hook.

Managed services declare background continuity. Scene hiding suspends foreground rendering and vision while an active speech session and its Live Activity can continue. Startup rollback, replacement and root stop invalidate the complete scope.

Speech-detection preferences cross the Actions/Agents boundary through an injected read-only port adapted in [Composition](Composition/README.md); policy and persistence remain with their owning modules.

Foreground preparation includes installed DeepFilterNet3 alongside existing models. Missing artifacts skip the optional step; installed-model load errors remain visible. App only composes preparation and preference/capability bindings; it does not process PCM.

Service factories support a separate storage root for an isolated Simulator run. The host uses the same registration graph for startup, scene transitions and shutdown. [Composition](Composition/README.md)
