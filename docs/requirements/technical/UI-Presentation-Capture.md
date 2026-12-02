# UI presentation capture and interaction

The assistant and the user inspect the same captured image. The capture comes from the foreground App after the target has been presented. Home windows and traditional App pages have separate Action namespaces, with shared native capture and coordinate handling.

## Behavior

- `UI.Window.snapshot` resolves a live home window by `windowID`. With the App active on Home, it expands a minimized target or focuses a target in the back, waits for actual presentation, and captures the window. It leaves the window expanded and in front.
- `UI.AppPage.snapshot` resolves a `pageID`, navigates when required, waits for the page to be presented, and captures the visible App page. The page remains open. Home page capture includes the home windows that the user sees.
- Each capture supplies one image to the user preview and the model request. Its ID binds the target, layout, time, and image geometry. Capture runs independently of web navigation and camera actions.
- Each namespace offers `tap` and vertical `swipe` for registered App-owned UI. They use the capture ID and normalized coordinates. A swipe moves a list by approximately one viewport or advances a paging control by one page, then reports movement or the boundary. Layout changes invalidate old input coordinates. Third-party web content participates in capture.

For UI gestures, reject a Web viewport capture ID before hit testing. The Action error must identify the required screenshot Action and the scope of supported controls. Update gesture parameter descriptions, localized model instructions and the Window Action regression.

For requested Web links and buttons, Web.Page.tap consumes the current session-scoped Web viewport screenshotID. WebPageContainer records visible HTML control identities and bounds for that image and performs one checked DOM activation. WebExecutionService validates and consumes the screenshot before dispatch. WebBrowsing owns the grant, routing instructions and localized description. Test target replacement, unsupported hits, one-shot dispatch and receipts.

## Implementation order

For Web page scrolling, the completion point is WebKit's measured change in vertical offset. The four scroll commands on `Web.Page.navigate` return the window reference, command, signed displacement in CSS pixels and whether the requested edge was reached. An already visible edge is a successful no-op. WebExecutionService clears the previous Web screenshot before scrolling. Page inspection and image capture are separate requests after this operation. Keep history navigation and reload compatible. Update the Web presenter, Action metadata, WebBrowsing instructions and their owning documentation. Exercise both actual WebKit displacement and the Action receipt when capture is unavailable.

1. Use iOS Simulator for UI verification. The isolated `Tests/UI/Window/PresentationCaptureProbe.swift` fixture confirmed the UIKit, WebKit, Metal and independent overlay markers in two frames. Physical capture and model parity remain separate acceptance items.
2. Composite the onscreen App host and its own overlay windows with UIKit in `UI/Shared`. Resolve the capture bounds through the mounted pane in `UI/Components/Window/WindowHost.swift` or the root window attached to `UI/Root/NavigationState.swift`. Reuse window restore/focus and App navigation, and wait for target presentation before capturing. Report stale or incomplete capture as a failure.
3. Register the independent Actions through `Actions/UI` and `ActionsBusinessAssembly`. Pin each image to its result and reuse the `Agents/Support/Chat` model attachment path. Use the same encoded image for user preview. Route `tap` and `swipe` through the live registered controls and scroll containers, rejecting invalid or stale targets.
4. Cover restore, focus, navigation, capture identity, stale input and scroll boundaries in engineering tests. Verify actual Web, camera and page captures and the model attachment on device. Update the owning UI, Actions, Agents and architecture READMEs with implemented contracts.

[Approved plan](https://chatgpt.com/space/page_4275a053439c8191a284e4e0a6a7f13a)
