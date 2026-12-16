# Home windows

WindowState accepts content renderers keyed by kind. Instances keep independent IDs and geometry. A live instance retains access to its renderer. The shared state includes the frame in scene points and the presentation revision. Resize applies to settled normal windows within the available scene and waits for native completion.

WindowState manages up to twelve windows. Camera and Album have single-instance kinds. Web and artifact content are identified by window. The state owns focus order, frame, mode, display title and optional subtitle. A presentation revision ties each transition receipt to its initiating request.

WindowHost mounts native panes on Home and reports when presentation settles. Minimized content retains its identity. Close removes the pane and its external reference. Domain owners decide how window transitions affect capture, playback or editing.

WindowAppearance validates supplied icons and measures minimized cards. Renaming a window updates its display without moving it or changing focus. The host uses the island boundary and safe area to lay out maximized content.

Camera surfaces share immutable input but have separate renderer lifetime. The photo surface fits the native aspect and emits black outside the image; background pose uses its existing fill projection. Window chrome remains content-neutral; sizing and visibility come from WindowState.

WindowChrome optionally shows WindowPresentation.activity beneath a minimized title; labels are capped at64 characters by WindowState. The generic shell does not interpret recording state or run a business timer. The title's drag/tap arbitration and separate right close target are retained.

WindowSizing.standard keeps the generic 2/3 safe-area default. WindowSizing.image fits an image aspect plus 52pt title and supplied controls height into safe bounds. Portrait defaults reserve 80pt at the top of the safe area for ordinary expanded overlay content, narrowing proportionally when needed; landscape stays centered. This is initial placement, not a live coupling to island state. Image size changes preserve the normal frame center and re-constrain it; maximized geometry uses the full viewport below the supplied top boundary, with a 4pt gap. WindowChrome keeps horizontal safe insets and extends maximized content to the physical bottom edge. Renderers own any clearance needed for bottom controls. WindowState computes visible area after subtracting the union of higher settled window rectangles, including cards. CameraState projects a lens holder from these presentation facts, active Face visibility and a domain handoff gate. ApplicationRootView keeps the Face tree and mounts independent background and window camera renderers. Presentation code never acquires camera resources.

Windows retain their last successfully presented revision. Failed receipts and remounting cannot grant lens authority. The photo image region must intersect the safe area and retain uncovered area to count as a visible camera surface.

WindowContent.web allows multiple independent windows. The shared limit across Web, artifacts and Camera is twelve windows. Each Web window renders its own UI.WebPageView; injected Actions lifecycle joins outstanding page/editor operations on minimize or close. WindowState does not inspect URLs, workspace revisions or model requests.

WindowState owns monotonically allocated window_N references for external Action/State use. Internal UUIDs continue to fence native presentation, asynchronous inputs and animations. reference(for:) and resolve(reference:) are the single mapping; closed/missing references and UUID strings cannot address a live window. All creators share this namespace.

The mounted WindowHost exposes the frontmost settled pane as a capture surface only when its native revision matches WindowState. The capture bounds include window controls. The controls share their existing typed command and prompt handlers with registered coordinate activation. [Shared capture](../../Shared/README.md#presentation-capture-and-input)
