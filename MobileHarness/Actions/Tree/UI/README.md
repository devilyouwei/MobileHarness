# Home windows and presentation components

[Development guide](../../AGENTS.md)

This directory owns [WindowCapabilities](WindowCapabilities.swift). These public contracts compile in FunctionContracts.

## Public interface and ownership

Loading UI exposes Home window operations and the windows, components and screenshots States. The directory lists the available child summaries. Loading a child adds its bound declarations, localized documentation and State to that caller's context. Internal role tools address Island directly.

```mermaid
flowchart LR
    Caller --> UIActionApp
    UIActionApp --> HomeWindows
    HomeWindows --> WindowExecutionService
    HomeWindows --> PresentationInteraction
    PresentationSnapshots --> PresentationInteraction
    UIActionApp --> UIIsland
    UIActionApp --> UIToast
    UIActionApp --> UINavigationObservation
```

[UIActionApp](UIActionApp.swift) binds [window commands](HomeWindowsCommands.swift), [window observations](PresentationSnapshotsReadings.swift) and the child nodes from services supplied by [Composition](../../Composition). The foundation UI owns rendering, input dispatch and authoritative window facts. Content apps own semantic commands and private business State. The [window guide](Resources/Instructions.en.md) describes capture and input.

| Child | Actions and State | Owner |
| --- | --- | --- |
| UI.Island | present, end, setPresentation, current | [Island](Island/) validates activity revisions, producer identity and expanded content. Omit activityID to create an activity and use the returned reference for updates. Receipts distinguish local presentation and ActivityKit submission. Thumbnail registration and cleanup are scoped to the producer. |
| UI.Toast | show, inspect, dismiss, visible | [Toast](Toast/) uses the shared Home notice service. Show returns the notice reference. Dismiss requires that same notice to remain visible. |
| UI.Navigation | current | [Navigation](Navigation/) observes the native page, path, overlay and availability. State sampling reads the scene without changing it. |

Loading and unloading change caller visibility. The host controls service lifetime and producer cleanup.

### Window execution

The `window` Action (command: focus, minimize, maximize, restore or close) and the `move` Action support scheduled Action and direct/returning Tool bindings. Finite transitions wait for UIKit receipts, fenced by UI revision/generation, and return Void on success. The caller still receives a typed execution completion. Invalid identity, closed root, resource/permission failure, busy domain and cleanup failures propagate.

Each installed App registers its renderer and lifecycle provider for its window kind through [AppSurfaceInstallation](../../Composition/AppSurfaceInstallation.swift). Registration of either side rolls back if the other side fails. A live instance prevents retirement of its kind.

WindowContentLifecycle.beginWindowTransition/endWindowTransition bracket lifecycle work and real UI completion. Domains can fence new device operations and join existing work before a presentation handoff. Default implementations are no-ops for content without such coordination. Failure/cancellation always releases a successfully acquired transition scope; minimized/restore semantics remain domain-owned.

Window Action parameters use canonical window_N strings. WindowExecutionService resolves them through WindowState before native lifecycle/animation work; internal UUIDs remain private. No parsing fallback accepts UUID Action parameters.

### Window interaction

UI.resize takes outer dimensions in scene points. UI.inspect reads current presentation facts. UI.snapshot focuses or restores the requested Home window and waits for its native pane. PresentationInteraction assigns ui_snapshot_N when capturing the image and returns it with window_N, pixel dimensions and capture time. Reading the screenshot state reuses the captured image.

UI.operate takes a component ID, an operation and the current shared snapshot. UI.tap and UI.swipe take normalized coordinates from that snapshot. Input checks Home visibility, scene, navigation generation, window revision and capture age. A dispatched operation consumes the input receipt. PresentationInteraction retains the latest capture per live target and admits one operation at a time.

Web viewport IDs produce uiCapture.wrongSnapshotSource before input dispatch. The UI gesture guide directs document scrolling to Web.navigate with the Web windowID. Web.tap owns links and buttons inside the document.

[PresentationInteraction](PresentationInteraction.swift) waits up to eight seconds for the requested native surface. Each retained capture expires after 90 seconds. A State read returns all unexpired current captures, with their original bytes and MIME types. Captures have no Agent or session ownership. Stop clears the image slots and their input-consumption markers.
