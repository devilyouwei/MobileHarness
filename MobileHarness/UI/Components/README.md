# Reusable presentation components

[PresentationComponent](PresentationComponent.swift) describes a visible native control through a surface-local ID, role, label, enabled flag, public value, choices and operations. PresentationButton shares one callback between touch and registered activation. Modifiers support text fields, toggles, pickers and passive containers. PresentationZoomView binds pinch and setZoom to the same 1–4 scale. Secure fields expose their role and label.

Root and feature views compose these components from UI-owned values. [Window](Window/README.md) manages pane identity, geometry and transitions. [Web](Web/README.md) owns the native web surface. [Island](Island/README.md) renders local and system activities. [RuntimeLog](RuntimeLog/README.md) presents execution evidence.

VoiceBars draws measured spectrum bands using a fixed native layer hierarchy. FadingCaption retains up to 320 complete characters. Appending text preserves the visible prefix's fade progress. A revision resets only the changed suffix, and finalized text or reduced motion appears immediately.

RetainedFullScreenCover keeps the underlying view mounted during presentation. LocalVideoPlayer plays a supplied local URL. Feature-specific camera frames, eyes and halo rendering live with their owning views.

LocalVideoPlayer uses AVKit VideoPlayer only for an already-owned local file URL. It owns one AVPlayer, pauses/replaces it on URL change, pauses on scene inactivity, and releases it on disappearance. It never requests camera/microphone/Photos permission or decides file disposition. Playback is manual. AVKit is permitted only for this rendering file by the import boundary checker.

## Web pages

[Web](Web/README.md) owns native WebKit loading, page observation, viewport snapshots and remote/local URL policies. Window supplies its shell; WebPageView mounts the retained renderer. Its native operation receipts and lifetime belong to WebPageContainer, not a SwiftUI page task.
