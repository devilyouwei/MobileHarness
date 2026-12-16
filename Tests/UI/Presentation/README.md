# Presentation tests

These tests cover presentation state and native entry points. They exercise observable behavior, failures, cancellation and cleanup through real interfaces and explicit test doubles. Real model and device cases require explicit opt-in.

## Test files

- [CodeHighlightingTests.swift](CodeHighlightingTests.swift)
- [ExecutionLogTests.swift](ExecutionLogTests.swift) checks filters, ordering after text or image changes, sample cleanup and rejection of late State results.
- [EyeGeometryTests.swift](EyeGeometryTests.swift) covers eye geometry and the listening wave’s response to level, high frequencies, invalid samples and Reduce Motion.
- [IslandStateTests.swift](IslandStateTests.swift) covers anchored expansion, spring overshoot and hit testing, short and multiline detail insets, symmetric corner hit areas, compact-only system status, camera-band protection, background selection, Reduce Transparency, loading placement, expanded handoffs, activity state, expansion preferences, swipe thresholds and detail text width with and without thumbnails.
- [IslandSystemPresentationTests.swift](IslandSystemPresentationTests.swift)
- [ListeningMotionTests.swift](ListeningMotionTests.swift)
