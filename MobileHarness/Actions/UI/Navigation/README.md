# Application navigation and window input

NavigationActions validates the destination and calls the presentation port with the original invocation. UI owns the navigation path and publishes page facts through `ui.navigation`. The `album` navigation destination opens the settings album. The separate Album.Window actions address the Home album browser.

## Window execution

WindowActions supplies focus/minimize/maximize/restore/move/close with pure windowID/position validation. WindowModule binds all six explicitly. WindowExecutionService holds at most one operation per admitted window; replacements cancel and join, closing rejects conflicting operations, and other instances continue independently. Public modes/geometry belong to UI WindowState. WindowContentLifecycle supplies domain pause/resume/close; minimize pauses before transition, restoring a minimized window presents before resuming, close joins domain work before exit. Move accepts finite normalized coordinates from 0 to 1.

All six use scheduled Action and direct/returning Tool bindings. Finite transitions wait for UIKit receipts, fenced by UI revision/generation, and return Void on success. The caller still receives a typed execution completion. Invalid identity, closed root, resource/permission failure, busy domain and cleanup failures propagate.

WindowContentLifecycle.beginWindowTransition/endWindowTransition bracket lifecycle work and real UI completion. Domains can fence new device operations and join existing work before a presentation handoff. Default implementations are no-ops for content without such coordination. Failure/cancellation always releases a successfully acquired transition scope; minimized/restore semantics remain domain-owned.

Window Action parameters use canonical window_N strings. WindowExecutionService resolves them through WindowState before native lifecycle/animation work; internal UUIDs remain private. No parsing fallback accepts UUID Action parameters.

## Window and App page interaction

`UI.Window.snapshot` restores or focuses an existing home window and waits for the native pane. `UI.AppPage.snapshot` opens or confirms the requested App page and waits for presentation. The scene and target remain presented after capture. Both Actions return a snapshot ID, target ID, dimensions and capture time. `PresentationInteraction` stores two recent captures and provides the scoped image reader. It admits one operation at a time and reports busy on overlap.

`UI.Window.tap`, `UI.AppPage.tap` and their `swipe` counterparts take the scoped snapshot ID and normalized coordinates. The service checks scene and navigation generation, window presentation revision and capture age. The UI validates the live control or scroll view. Activation or scrolling consumes that capture's input coordinates, while the image stays available as evidence until expiry or replacement.

Web viewport IDs produce uiCapture.wrongSnapshotSource before input dispatch. Web.Page.tap owns links and buttons inside the document.

[PresentationInteraction](PresentationInteraction.swift) waits up to eight seconds for the requested native surface. Each retained capture expires after 90 seconds. A state read returns only unexpired captures for the supplied scope. Stop clears the image slots and their input-consumption markers.
