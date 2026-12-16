# Window tests

These tests cover window presentation, WebKit and native capture. State tests use controlled presentation receipts. Native integration and UI automation report their results separately.

| File | Level and entry point |
| --- | --- |
| [WindowStateTests.swift](WindowStateTests.swift) | Unit tests for window geometry, identity, modes and presentation receipts, including album singleton focus and full viewport coverage below the 4 pt Island gap in both orientations. The geometry tests cover the shell. Verify renderer coverage separately with a solid color in a maximized iOS window and compare the final screenshot row with the fill. |
| [WebPageTests.swift](WebPageTests.swift) | Unit and integration tests for URL policy, native macOS WebKit pixels, screenshot-bound button activation and stale-target rejection, scroll displacement and boundaries, and previews. |
| [WebSimulatorAcceptance.swift](WebSimulatorAcceptance.swift) | iOS WebKit integration fixture run by [test-webkit-simulator.sh](../../../scripts/simulator/test-webkit-simulator.sh). |
| [WriterRecordsUITests.swift](WriterRecordsUITests.swift) | XCTest UI automation for the Settings menu, Album round trip, record navigation and idle workspace panel run by [test-writer-records-simulator.sh](../../../scripts/simulator/test-writer-records-simulator.sh) with the `WRITER_UI_ACCEPTANCE` flag. |
| [PresentationCaptureProbe.swift](PresentationCaptureProbe.swift) | Isolated iOS capture probe. Build with [PresentationCapture.swift](../../../MobileHarness/UI/Shared/PresentationCapture.swift), `PRESENTATION_CAPTURE_PROBE`, a scene manifest and a dedicated test bundle ID. |

The capture probe renders UIKit, WebKit and Metal markers in one scene and a yellow marker in a separate overlay window. It captures the main view hierarchy and a two-window composite at each of two visual states. In the test App's Documents directory, `capture-probe.json` records the completion flags and sampled pixels. The paired PNGs preserve the complete images. UIKit, WebKit and Metal should change from red, green and blue to cyan, magenta and white. The overlay should be yellow in both composite captures. Compare these values and images with a visible screenshot from the same fixture on the same device. A completion flag alone does not establish that the expected surfaces appear. The probe uses synthetic Metal content and does not exercise the production Camera window.

The production-path check captures both the App bounds and a smaller pane. It activates a registered SwiftUI button and checks upward and downward native scrolling, rejection of stale coordinates and the scroll boundary. A plain SwiftUI Settings button rejects coordinate activation, and a native modal blocks both new captures and input from the previous snapshot. The result and the encoded images appear in the same Documents directory.
