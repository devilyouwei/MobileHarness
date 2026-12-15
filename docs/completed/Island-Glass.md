# Expanded Island glass

Use a black camera band that blends into a translucent dark system material on the in-app Island. Keep the compact pill black and preserve loading placement, status geometry, gestures and the 220 ms handoff. Leave the system Live Activity under iOS control.

In UI/Components/Island, IslandState owns a selectable local background style, defaulting to gradient glass. IslandHost resolves compact and Reduce Transparency to black. Its UIKit backdrop clips live blur, a restrained lower rim and a vertical black gradient to the existing animated shape. Keep the sensor band opaque at all sizes. Animate a black cover with the existing shell, resume interrupted transitions from their visible values, and keep the material stable during expanded replacements. Avoid fading a blur ancestor under Reduce Motion.

Update the Island README and Tests/UI/Presentation README. Cover style selection, accessibility, protected geometry and handoffs in IslandStateTests. Run repository checks and simulator builds. Inspect a native rendering if available.

## Validation on 2026-12-16

All five simulator schemes and app resource checks passed. The isolated Swift Testing run passed 61 selected UI cases, including both new background tests. A temporary iPhone 17 Pro simulator host linked the built UI module and displayed demo content over a colored background. Screenshots verified the black compact pill, solid alternative and expanded gradient before and after a 120 ms gap. No physical device was tested.

Repository boundaries, Python checks (28), Swift formatting and plist validation passed. The repository Swift run was stopped after ten minutes waiting for another SwiftPM process to release the build directory. A separate broader UI run ended during a native camera test without a suite summary. Research regressions and model experiments were not run.
