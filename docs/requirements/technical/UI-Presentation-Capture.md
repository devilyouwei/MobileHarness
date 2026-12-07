# UI presentation capture and interaction

The assistant and the user inspect the same captured image. The capture comes from the foreground App after the target has been presented. Home windows provide the model-facing capture and input surface. Native navigation pages are touch-operated.

## Behavior

- `UI.Window.snapshot` resolves a live home window by `windowID`. With the App active on Home, it expands a minimized target or focuses a target in the back, waits for actual presentation, and captures the window. It leaves the window expanded and in front.
- Each capture supplies one image to the user preview and the model request. Its ID binds the target, layout, time, and image geometry. Capture runs independently of web navigation and camera actions.
- The Window module offers `tap` and vertical `swipe` for registered App-owned UI. They use the capture ID and normalized coordinates. A swipe moves a list by approximately one viewport or advances a paging control by one page, then reports movement or the boundary. Layout changes invalidate old input coordinates. Third-party web content participates in capture.

For UI gestures, reject a Web viewport capture ID before hit testing. The Action error must identify the required screenshot Action and the scope of supported controls. Update gesture parameter descriptions, localized model instructions and the Window Action regression.

For requested Web links and buttons, Web.Page.tap consumes the current session-scoped Web viewport screenshotID. WebPageContainer records visible HTML control identities and bounds for that image and performs one checked DOM activation. WebExecutionService validates and consumes the screenshot before dispatch. WebBrowsing owns the grant, routing instructions and localized description. Test target replacement, unsupported hits, one-shot dispatch and receipts.

WebExecutionService, PresentationInteraction, IslandState, HomeNoticeState and CameraRecordingSession allocate web_snapshot_N, ui_snapshot_N, activity_N, toast_N and recording_N respectively. Receipts, State and subsequent operations share the reference issued by the owning object. Keep native window, activity, issue and movie identities for lifecycle and execution checks. Cover creation, reuse, replacement and stale references in the owning tests and document the contracts in the UI, Web and Camera READMEs.

UI State exposes the activity reference and presentation facts, and the native navigation page and path. IslandActivities and PresentationSnapshots omit session ownership and native route item identities. NexArmControlService and ArmConnectionFacts project connection health while the native connection identity stays with the device link. ArtifactService uses the stored revision to fence publication and returns the workspace reference, summary and verification. Keep State reflection, localized field descriptions and the owning UI, NexArm and Editor READMEs aligned with these projections.

## Implementation order

Expose the page-scroll route in the mounted Web and UI instructions and their localized Action descriptions. Use the windowID from Web.screenshot or the Web action receipt. Explain document direction and measured completion, and retain the wrong-source guard for Home gestures. Document routing in both owning READMEs and verify the packaged guides and existing scroll and wrong-source tests.

For Web page scrolling, the completion point is WebKit's measured change in vertical offset. The four scroll commands on `Web.Page.navigate` return the window reference, command, signed displacement in CSS pixels and whether the requested edge was reached. An already visible edge is a successful no-op. WebExecutionService clears the previous Web screenshot before scrolling. Page inspection and image capture are separate requests after this operation. Keep history navigation and reload compatible. Update the Web presenter, Action metadata, WebBrowsing instructions and their owning documentation. Exercise both actual WebKit displacement and the Action receipt when capture is unavailable.

1. Use iOS Simulator for UI verification. The isolated `Tests/UI/Window/PresentationCaptureProbe.swift` fixture confirmed the UIKit, WebKit, Metal and independent overlay markers in two frames. Physical capture and model parity remain separate acceptance items.
2. Composite the onscreen App host and its own overlay windows with UIKit in `UI/Shared`. Resolve the capture bounds through the mounted pane in `UI/Components/Window/WindowHost.swift`. Reuse window restore/focus and confirm Home visibility, and wait for target presentation before capturing. Report stale or incomplete capture as a failure.
3. Register the independent Actions through `Actions/Tree/UI` and `ActionsBusinessAssembly`. Pin each image to its result and reuse the `Agents/Support/Chat` model attachment path. Use the same encoded image for user preview. Route `tap` and `swipe` through the live registered controls and scroll containers, rejecting invalid or stale targets.
4. Cover restore, focus, navigation, capture identity, stale input and scroll boundaries in engineering tests. Verify actual Web and camera window captures and the model attachment on device. Update the owning UI, Actions, Agents and architecture READMEs with implemented contracts.

[Approved plan](https://chatgpt.com/space/page_4275a053439c8191a284e4e0a6a7f13a)
