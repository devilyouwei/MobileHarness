# Generic GUI Actions

[Development guide](../../AGENTS.md)

## Public interface and ownership

UIActionApp is the only public Node for this App. Its annotated instance methods expose direct `UI.member` addresses. Loading `UI` exposes its direct Actions and States, with no intermediate module. Private implementation services receive the same injected business/native owners and retain their original resource, cancellation and cleanup responsibilities. They publish no second Node or declaration catalog.

```mermaid
flowchart LR
    Caller[Mounted caller] --> App[UIActionApp]
    Host[Composition] -->|Injected existing owners| App
    App --> Native[Foundation capability ports]
```

## Internal flow

```mermaid
flowchart TD
    Entry[App instance] --> Metadata[Annotated Actions and States]
    Metadata --> Commands[Ordinary command services]
    Metadata --> Observations[Ordinary observation services]
    Commands --> Owners[App-owned business services]
    Observations --> Owners
    Metadata --> Context[Shared tree and context reflection]
```

## Published members

Actions: `UI.presentActivity`, `UI.endActivity`, `UI.setActivityPresentation`, `UI.showToast`, `UI.dismissToast`, `UI.inspectToast`, `UI.resize`, `UI.operate`, `UI.focus`, `UI.minimize`, `UI.maximize`, `UI.restore`, `UI.move`, `UI.close`, `UI.snapshot`, `UI.tap`, `UI.swipe`, `UI.inspect`.

States: `UI.island`, `UI.navigation`, `UI.screenshots`, `UI.toast`, `UI.windows`, `UI.components`.

[Resources](Resources/) contains the single UI.xcstrings catalog with root member keys. [Instructions](Resources/Instructions.en.md) contains the combined workflows. No startup loading policy is declared by this App. State readers observe existing owners and never activate native services for reflection. Host binding omits unavailable capabilities.

## Source layout

All Swift files live directly in this App directory. UIActionApp.swift owns self-description and binding. Files ending in Commands.swift implement grouped business operations; files ending in Readings.swift implement observations and their reflected value types. Other source files retain the business services, native adapters, resources and algorithms named below. Implementation grouping does not create model-visible path components.

## Business contracts

### Responsibility and interfaces

UIActionApp exposes generic Home window operations, component input, captured presentation State, Toast notices and Island activities. Foundation UI owns native components, rendering, input dispatch and authoritative window facts. Business apps own semantic commands and private business State. Use their semantic operations before generic coordinate input.

Expression, Avatar, Bluetooth and Camera own their respective feedback. Native settings and records pages own their rendering. UIActionApp injects none of their services and imports none of their implementations. Cross-app host wiring belongs to [Composition](../../Composition).

```mermaid
flowchart LR
    Caller[Authorized caller] --> App[UI app]
    Host[Host composition] -->|window and activity ports| App
    App --> GUI[Foundation UI]
```

### Internal owners

```mermaid
flowchart TD
    Entry[UIActionApp] --> Windows[HomeWindows]
    Entry --> Toast[HomeNotices]
    Entry --> Capture[PresentationSnapshots]
    Entry --> Island[IslandActivities]
    Windows --> Shared[PresentationInteraction]
    Toast --> Shared
    Capture --> Shared
```

[Window](README.md) owns window transitions, capture, component and coordinate input, Toast operations and the reflected window/component/screenshot values. The three Node owners share one PresentationInteraction supplied by composition. Captures retain original bytes and remain readable through loaded State without Agent ownership. Input still checks scene, generation, revision and freshness.

[Runtime](README.md) owns Island activity commands and native activity submission. [Resources](Resources) contains only these GUI Nodes' bilingual descriptions. [Instructions](Resources/Instructions.en.md) explains semantic-operation preference and capture/input workflows.

### Lifetime and failure

Loading a Node changes capability visibility. The host owns native service lifetime. WindowContentLifecycle joins the owning business app's pause/resume/close work; UI does not implement camera, album or browser semantics. Finite transitions join native receipts. Invalid identities, stale captures, unavailable capabilities and cleanup failures propagate. Native settings and navigation pages have no model-facing control surface.

### Public State observations

UI.navigation exposes retained native navigation as read-only facts. UI.island exposes activities and local/system presentation outcomes. Model page control remains absent. State metadata, descriptions and serialization belong to this app; the GUI/native SDK supplies ordinary typed values only.

### Runtime implementation

IslandActivities owns UI.Island present, end and setPresentation. IslandCommand validates content and revision before IslandPresentationService submits it to foundation UI. The trusted execution identity determines the activity owner. These execution checks are independent of shared screenshot State.

UI owns local layout, mounting, animation, capacity, ActivityKit submission and teardown. setPresentation accepts compact or expanded; expanded requires detail. Receipts distinguish local completion from system submission, so local presentation can succeed when Live Activities are disabled. Thumbnail registration and cleanup remain scoped to the submitting activity.

The service retains its existing explicit stop lifecycle. Producer roles join cleanup before retiring their execution authority. This directory contains no voice, expression, Bluetooth, settings or camera presentation orchestration. Cross-app bindings belong to [Composition](../../Composition).

### Window implementation

### Window execution

All six use scheduled Action and direct/returning Tool bindings. Finite transitions wait for UIKit receipts, fenced by UI revision/generation, and return Void on success. The caller still receives a typed execution completion. Invalid identity, closed root, resource/permission failure, busy domain and cleanup failures propagate.

WindowContentLifecycle.beginWindowTransition/endWindowTransition bracket lifecycle work and real UI completion. Domains can fence new device operations and join existing work before a presentation handoff. Default implementations are no-ops for content without such coordination. Failure/cancellation always releases a successfully acquired transition scope; minimized/restore semantics remain domain-owned.

Window Action parameters use canonical window_N strings. WindowExecutionService resolves them through WindowState before native lifecycle/animation work; internal UUIDs remain private. No parsing fallback accepts UUID Action parameters.

### Window interaction

UI.resize takes outer dimensions in scene points. UI.inspect reads current presentation facts. UI.snapshot focuses or restores the requested Home window and waits for its native pane. The receipt identifies the window and capture, pixel dimensions and capture time. Reading the screenshot state reuses the captured image.

UI.operate takes a component ID, an operation and the current shared snapshot. UI.tap and UI.swipe take normalized coordinates from that snapshot. Input checks Home visibility, scene, navigation generation, window revision and capture age. A dispatched operation consumes the input receipt. PresentationInteraction retains the latest capture per live target and admits one operation at a time.

Web viewport IDs produce uiCapture.wrongSnapshotSource before input dispatch. Web.tap owns links and buttons inside the document.

[PresentationInteraction](PresentationInteraction.swift) waits up to eight seconds for the requested native surface. Each retained capture expires after 90 seconds. A State read returns all unexpired current captures, with their original bytes and MIME types. Captures have no Agent or session ownership. Stop clears the image slots and their input-consumption markers.

### Node ownership

[HomeWindows](HomeWindowsCommands.swift) co-locates operations with windows and components State. [HomeNotices](HomeNoticesCommands.swift) owns show/dismiss/inspect and visible Toast State. [PresentationSnapshots](PresentationSnapshotsReadings.swift) owns screenshot State and the reflected presentation value schemas. The app injects the same PresentationInteraction into these owners; State readers never initiate capture. Inspection uses the bound State reader rather than a parallel serialization path.
