# Reusable presentation components

[PresentationComponent](PresentationComponent.swift) describes a visible native control through a surface-local ID, role, label, enabled flag, public value, choices and operations. PresentationButton shares one callback between touch and registered activation. Modifiers support text fields, toggles, pickers and passive containers. PresentationZoomView binds pinch and setZoom to the same 1–4 scale. Secure fields expose their role and label.

Root and feature views compose these components from UI-owned values. [Window](Window/README.md) manages pane identity, geometry and transitions. [Web](Web/README.md) owns the native web surface. [Island](Island/README.md) renders local and system activities. [RuntimeLog](RuntimeLog/README.md) presents execution evidence.

[VoiceFeedback](VoiceFeedback.swift) maps up to 32 smoothed microphone bands to peak and RMS energy. The upper 12 bands modulate the finer wave detail. A SwiftUI color effect uses the UI package’s [Metal library](../Conversation/ListeningHalo.metal) to draw three overlapping translucent ribbons on a 176 × 76 point surface. Each ribbon spans two moving curves. A shared envelope tapers the ends while the microphone level controls amplitude and brightness. The timeline requests at most 30 ticks per second and interpolates signal changes over 90 ms. Reduce Motion freezes the wave without reading live bands.

FadingCaption retains up to 320 complete characters. Appending text preserves the visible prefix's fade progress. A revision resets only the changed suffix, and finalized text or reduced motion appears immediately.

[CodeHighlighting](CodeHighlighting.swift) maps a workspace path to a grammar and tokenizes text in one pass into UTF-16 ranges of keywords, types, strings, numbers, comments, tags, attributes, headings and emphasis, with an iOS color for each kind. Grammars cover markup (HTML, XML, SVG and plist, with `<script>` as JavaScript and `<style>` as CSS), CSS, C-like and hash-comment script languages, SQL, Lua, JSON, YAML, TOML, INI and properties, and Markdown with fenced code highlighted by its info string. Plain text, CSV, README and LICENSE have no grammar, and texts above 200,000 UTF-16 units return no tokens. Editor and Vim apply the tokens; the highlighter never edits text.

[LandscapeContent](LandscapeContent.swift) lays its content out in landscape. When the offered area is taller than wide, the content receives the swapped size and is rotated 90° clockwise, to be read with the device turned left; a wider area is used unrotated. One view tree serves both shapes, so content state survives resizing, and keyboard insets do not change its size. The window chrome stays with WindowHost.

RetainedFullScreenCover keeps the underlying view mounted during presentation. LocalVideoPlayer plays a supplied local URL. Feature-specific camera frames, eyes and halo rendering live with their owning views.

LocalVideoPlayer uses AVKit VideoPlayer only for an already-owned local file URL. It owns one AVPlayer, pauses/replaces it on URL change, pauses on scene inactivity, and releases it on disappearance. It never requests camera/microphone/Photos permission or decides file disposition. Playback is manual. AVKit is permitted only for this rendering file by the import boundary checker.

## Web pages

[Web](Web/README.md) owns native WebKit loading, page observation, viewport snapshots and remote/local URL policies. Window supplies its shell; WebPageView mounts the retained renderer. Its native operation receipts and lifetime belong to WebPageContainer, not a SwiftUI page task.
