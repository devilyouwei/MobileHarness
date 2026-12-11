# WebKit page presentation

WebPageContainer owns window-scoped web sessions and WebPageView mounts their native surfaces. Loading, capture and interaction use the session associated with the window ID.

UIContainer owns WebPageContainer. WebPagePresenting exposes remote and local loading, observation, capture, history navigation, scrolling and close. Cross-site navigation in one Web window preserves its page history. Root composes the views and Actions owns business operations and files.

WebPagePolicy accepts HTTP and HTTPS remote URLs and validates confined local entries. A local entry defaults to its parent as the read root. The host can supply a readAccessRoot for nested entries and sibling assets. The root comes from the host and is used for both navigation checks and WebKit file access. Local navigation rejects escapes and symbolic links, and content rules block HTTP and WebSocket subresources. Switching between remote and local contexts replaces the WKWebView and ephemeral data store. The renderer uses public WebKit APIs and normal certificate handling.

One native load can run at a time, with a 25-second deadline. Delegate completion, failure, cancellation, process termination and root deactivation end the wait. JavaScript reads and snapshots have 10-second deadlines and reject stale callbacks. A timeout releases the current native page. Closing clears navigation, delegates and the surface. The next use can recreate the view. Minimizing a window cancels its Action and unmounts its surface. Saved artifacts have their own lifetime.

Observation returns a bounded title, up to 8,000 UTF-8 bytes of body text and up to eight JavaScript errors totaling 2,048 bytes. Each error carries its message and, when the engine reports them, file, line, column and the first stack lines; an error from a `file:` script is opaque ("Script error."), so the recorder names the script via `document.currentScript` instead. Snapshot requires an available, loaded, visible and mounted view with valid dimensions. It produces a 1024-pixel-wide JPEG of up to 4 MiB. A page can continue updating after loading. Callers may request a fresh observation or snapshot.

## Viewport scrolling

On a mounted page, scroll(_:) issues one command in WebKit's isolated client world. Up and down request 80% of the viewport height. Top and bottom request the corresponding document edge. The same script measures window.scrollY before and after an instant scroll, even on pages styled for smooth scrolling. The signed delta uses CSS pixels. The boundary flag describes the requested edge within one CSS pixel. Scrolling advances the preview revision and completes with these measurements. Page observation and pixel capture have separate entry points.

## Sessions and passive state

The root indexes independent Web and artifact sessions by window UUID with the same capacity as WindowState. Creation, removal and closure own the lifecycle. Availability propagates to children, and local loads select JavaScript preferences before navigation. The host passes a readable window reference at creation. The renderer provides typed observations to the Web App in Actions. Explicit native observation returns the page address; the Actions-owned State reader publishes only the public Web facts. WindowState owns window mode, phase and stacking order.

The shared 8 KiB observation budget accommodates twelve sessions. Cached titles are limited to 128 UTF-8 bytes and exposed remote URLs to 256. Oversize fields project as unknown. Explicit observations provide the full URL and bounded page text. A new navigation or document update cancels in-flight native reads, with generation and callback tokens rejecting late results. Competing navigations receive busy.

## Offline Markdown

The caller supplies the application language and translated diagram labels. Diagnostics use English. renderMarkdown uses a disposable WebKit document and pinned markdown-it and Mermaid assets from the UI bundle. Mermaid loads on demand. Content security policy and local network rules block external resources. Markdown arrives as a JavaScript argument. Completion, failure or cancellation releases the page.

The renderer supports CommonMark, tables and strikethrough. It escapes raw HTML and restricts links to HTTP(S). A workspace SVG link displays its text and the isolated image. Relative SVG images inside the same workspace root may be embedded as individual data URIs within a combined 2 MiB budget. Other images display alt text. Complete inline SVG blocks are isolated as images with a namespace added if needed. Invalid or oversized blocks remain code. Strict Mermaid rendering allows 16 diagrams, 16 KiB of source per diagram, 2 MiB of combined SVG and 250 edges. Configuration overrides are rejected. Invalid diagrams preserve their source and diagnostics while later diagrams continue.

## Local PDF rendering

exportLocalPDF uses an independent page and confined read root to render A4 pages with public UIPrintPageRenderer and UIGraphicsPDFRenderer APIs. The PDF contains selectable text. Page dimensions are 595.28 by 841.89 points with 28-point margins. Output is limited to 100 pages and 16 MiB. Cancellation is checked while loading and between pages. Local navigation and network restrictions apply. Scripts in the full document may execute, with animations captured in their current state. The caller owns artifact lookup, sharing and business export scheduling.

## Continuous local previews

Within one read root, updateLocalPreview creates a document with page scripts disabled and applies later DOM updates in the isolated defaultClient world. It preserves the native view, document and body. Matching IDs and data-key attributes take precedence over type and order for node reuse. Source is passed as data. Patches remove scripts, event attributes, active embeds and refresh directives, resolving resource URLs against the new entry. New stylesheets load disabled and switch on together after preparation. Preparation failures preserve the old document. Existing content rules block remote subresources.

Each commit samples the visual viewport and measures the reading anchor’s movement within it after WebKit has laid out the patch. The correction accounts for WebKit’s own scroll anchoring at non-default zoom. When the anchor is removed, the preview restores the previous position within the new scroll bounds. Touch, wheel and native inertial scrolling take precedence. A stable documentEntry can host resources from successive versioned entries within the same root. The caller owns file writes and retention.

loadLocal(preservingViewport:) performs a full scripted navigation, saving relative native zoom and content offset and restoring them within the new content bounds after layout. It waits up to 500 ms for zoom bounds and avoids redundant pageZoom writes. On iOS a touch-transparent snapshot covers the transition. Returning to a stable preview host retains the overlay and old viewport through the first DOM checkpoint. Incremental preview preserves document identity. Reload uses the latest entry.

Document mutation owns one in-flight slot, rejecting concurrent observations, captures and navigation as busy. Beginning mutation cancels old native reads. Style preparation observes cancellation, preview revision, native generation and the 10-second deadline. Hiding or closing cancels pending previews. This component operates on HTML and viewport state.

WebPageView accepts an optional host subtitle. Otherwise the header shows a local-work label or remote address. The root caches isAvailable so a presenter can decide whether to defer rendering without constructing a view.

## Screenshot identity

snapshotIdentity reads a mounted, visible, available native viewport with valid dimensions after load and document update. The identity includes page generation, content revision, dimensions and zoom. On iOS it includes content offset, content size and native zoom and becomes unavailable during gestures or deceleration. Explicit navigation and scrolling advance the revision. The caller can reject stale pixels using this identity. UI owns presentation and the caller owns image storage. Remote asynchronous DOM changes are observed on demand.

The general App capture includes the mounted WebKit surface. Coordinate input on embedded WebKit content uses the Web page interface. [Shared presentation capture](../../Shared/README.md#presentation-capture-and-input)

Web snapshots requested for interaction record visible main-document links and buttons in the isolated content world. A normalized tap verifies the viewport, live hit element, bounds, label and destination before dispatching one DOM click. Embedded frames and native browser chrome are outside this interface.
