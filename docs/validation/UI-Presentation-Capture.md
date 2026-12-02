# UI presentation capture verification

## iOS Simulator

On December 2, 2026, an isolated iPhone 17 Pro simulator running iOS 27 verified the [presentation capture fixture](../../Tests/UI/Window/PresentationCaptureProbe.swift). The two-frame probe confirmed UIKit, WebKit, Metal and App-owned overlay pixels before and after an update. It also decoded the actual JPEGs produced by [PresentationSurface](../../MobileHarness/UI/Shared/PresentationCapture.swift). The 644 × 1400 page image contained all four visible markers. The 1062 × 698 pane image retained its expected marker. Both paths use the same capture method.

The interaction fixture activated a registered SwiftUI button exactly once, scrolled a UIKit container in both directions, rejected the coordinates from before the scroll and reported its upper boundary. The probe writes the image bytes and marker values to the isolated App's Documents directory. Local evidence is under `/tmp/mh-capture-probe/`, including `capture-probe.json`, `production-page.jpg` and `production-window.jpg`.

## Engineering and build

- The complete UI module and the Window/AppPage Action source set passed separate compilation against the iOS Simulator SDK.
- The focused window, Gateway and Skill run passed 20 tests. It covered malformed target, coordinate and direction inputs, Action authorization, window lifecycle and window presentation state.
- The broad catalog authorization test reported an additional ungranted `UI.Island.setPresentation` declaration. The new Window and AppPage declarations were all granted.
- `./scripts/check.sh` in the feature-only worktree stopped at the missing `MobileHarness/Actions/Speech/Support/README.md`. The eight offline Python engineering tests passed separately.
- The shared workspace build encountered package-variant and in-progress Vision dependency errors. An arm64 build of the complete `MobileHarnessSimulator` App passed in a feature-only worktree after isolating the package cache. Actions translations, Agent/Skill resources, the Live Activity extension and App localization passed bundled-resource verification. The App installed and remained running on the isolated simulator in the launch smoke test.

Physical-device capture, timing across independent display surfaces, and a real model session with screenshots attached remain separate acceptance items. The simulated Metal fixture is not a camera-device test. The signed App was subsequently installed on the paired iPhone 17 Pro. Device launch and physical capture are separate checks.

## Web scroll receipts

The Action regression verified all four scroll commands, propagation of a renderer failure, and successful movement with screenshot identity unavailable. It also checked that scrolling cleared the old image and performed neither observation nor capture. The native macOS WebKit test exercised smooth-scroll CSS, positive and negative displacement and a repeated command at the edge.

On the iPhone 17 Pro simulator, a probe linked the production UI target and compared each receipt to the resulting WebKit page offset on a six-viewport document. The first down command moved 590 CSS pixels. Bottom advanced another 3,126, then a second down returned zero with the edge flag set and the document still at 3,716. Up moved back 590 and top returned the document to zero. The action target clamps the requested offset before dispatch and skips a redundant command at the edge. The simulator measurements are in `/tmp/mh-web-scroll-sim-final.log`.

Physical build 2026120202 installed over 2026120201 on the iPhone 17 Pro and launched successfully. The production session on the originally reported website has not been replayed.

## Web link and button activation

Build 2026120203 installed and launched on the paired iPhone 17 Pro. A separate iPhone 17 Pro simulator fixture used the production WebPageContainer to activate an HTML button at normalized coordinates (0.4, 0.46), checked its handler ran once, rejected a changed button and opened a linked page whose title matched the destination. The fixture used a local document. The original remote site and a live model choosing the Action remain unverified.

Four focused Swift tests passed for native WebKit, Web receipt consumption, the wrong-source error on Window.tap, and parsing examples against the model's effective WebBrowsing catalog. All five simulator builds and resource checks passed. The repository-wide check stopped at the previously documented missing Speech/Support README. The eight offline Python engineering regressions passed separately.
