# Expanded Island spacing

Use option B in UI/Components/Island/IslandHost.swift. Start detail content at the bottom of the compact header (110/3 pt) with no extra gap and reserve 28 pt below. Keep measurement and rendering in sync. Document the one-line change for equal spacing (option A) at the inset constant. Preserve the compact shell, status visibility, corners and glass. Update the Island and Presentation tests READMEs. Verify short and multiline layouts in Tests/UI/Presentation/IslandStateTests.swift, then run scripts/check.sh and scripts/build-ios.sh.

## Validation on 2026-12-16

The detail now uses the compact header height above and 28 pt below. The comment at detailBottom records the equal-inset alternative. The production IslandHost rendered a sample two-line detail on an iPhone 17 Pro simulator. All five simulator builds passed. The initial full check failed only the new mixed numeric type equality assertion. After using the existing layout tolerance, all 37 Island state tests and the complete 225-test UI target passed on rerun. The serial phase passed 224 tests. No physical device, research regression or real-model experiment was run.
