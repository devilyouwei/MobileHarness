# Web page actions

WebModule binds Web.Page operations to WebExecutionService. The service addresses the requested window and delegates native navigation, inspection and interaction to the UI web port.

[Page](Page/) owns the function definitions and WebExecutionService. Tools execute directly and Actions use ChannelScheduler. The service accepts one operation at a time, rejects overlap with busy and joins cancelled work. The renderer implements [WebPagePresenting](../../UI/Components/Web/README.md). [Artifacts](../Artifacts/README.md) owns workspace files and deterministic edits. [Writer](../../Agents/Writer/README.md) owns the authoring workflow.

Browse opens a Web window or loads a URL into an explicitly targeted Web window. Each window keeps its own WebKit page and history. Inspect, snapshot and navigate resolve an existing Web or Writer window through the shared WindowState. Omitting the target selects the most recently focused Web window. Explicit snapshot and navigation targets must be expanded. Receipts identify the actual window_N and conceal local filesystem paths. Web content is untrusted evidence. Closing a window releases its session. Minimizing it cancels matching work. Stopping the service joins outstanding work and releases the remote sessions.

## Scroll receipt

The up, down, top and bottom commands on Web.Page.navigate clear the previous Web image before invoking the presenter's scroll method. Once WebKit returns its measured change, the service returns windowID, command, scroll.deltaY (signed CSS pixels) and scroll.atBoundary (the edge in the requested direction). A zero displacement at that edge confirms the window was already there. The caller can inspect text or request a fresh screenshot separately. Errors from the scroll operation propagate to its caller.

## Current screenshot State

WebExecutionService owns one in-memory image slot. Browse, explicit snapshot, history navigation and reload invalidate the old image before work and can publish a fresh screenshot on success. Inspect only reads the page. PlatformKit compresses the image to JPEG with a longest side of 1568 pixels, a maximum of 1,048,576 pixels and a 1 MiB byte limit. Before publishing, the service rechecks cancellation, page instance, capture identity and visibility. Failed or late captures leave the slot empty. Closing or minimizing the target and stopping the service invalidate its image.

Reading screenshotSnapshot(scope:) returns at most one image with revision, windowID, screenshotID and capturedAt. The reader enforces session scope, checks the existing viewport identity and performs no JavaScript, capture or disk I/O. A visible window can retain its image across focus changes and conversation turns. Dynamic page content reflects the time of the last successful capture.

App injects ActionsBusinessBindings.readWebScreenshot into Agents as actions.web.screenshot. WebBrowsing selects this State for per-request Chat projection. Action state readers supply byte-free diagnostic facts. Image-bearing receipts reference the screenshot by ID. The model request log records the actual attachment.

Web.Page.tap takes the current Web screenshotID as snapshotID and normalized coordinates. It checks the session, window, renderer and viewport identity, consumes the image and returns activated after link or button dispatch. Inspect the destination separately.
