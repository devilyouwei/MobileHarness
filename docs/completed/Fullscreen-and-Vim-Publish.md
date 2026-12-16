# Fullscreen content and Vim publication

The UI WindowHost must let maximized renderers reach the viewport bottom. Keep WindowGeometry's 4 pt Island gap, horizontal protection and normal and minimized layouts. Check the bottom edge and gap in WindowStateTests and inspect a native renderer.

VimService must handle successful publishWorkspace like saveWorkspace after ArtifactService persists the whole source. Refresh the saved baseline for every buffer and notify the surface. Rendering alone and failed writes must retain dirty indicators. Verify stored content, inspect, pane titles, status and later edits in VimServiceTests.

Update the UI/Components/Window, Actions/Tree/Vim and corresponding test READMEs. No cross-module interface changes. Run scripts/check.sh and scripts/build-ios.sh.

## Validation on 2026-12-16

WindowChrome now applies only the horizontal safe insets. In an iPhone 17 Pro simulator running the production WindowHost with a solid sample renderer, all 1,206 pixels of the last screenshot row matched the content fill. Window geometry tests verified the 4 pt top gap in both orientations.

Successful publication now shares the saveWorkspace baseline update and surface notification. The new Vim service regression verified persisted HTML, clean inspect and visible pane state, subsequent edits and a conflicting publication. All 41 Vim and Writer tests and 13 window tests passed separately. The full scripts/check.sh run passed, as did all five scripts/build-ios.sh simulator builds. No physical device, research-tool regression or real-model run was performed.
