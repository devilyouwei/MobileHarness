# Expanded Island status clearance

In UI/Components/Island/IslandHost.swift reduce only the expanded top corner radius to 28 points so the time and battery sit clear of the curve. Preserve the 50-point bottom radius cap, compact capsule, status positions, material and timing. Derive the shell, backdrop, glass and hit regions from the same geometry, including interrupted transitions. Update the Island and Tests/UI/Presentation READMEs. Exercise short and multiline details, top and bottom corner hits and compact geometry in IslandStateTests. Run engineering checks and simulator builds and review a multiline simulator rendering.

## Validation on 2026-12-16

The expanded top radius now caps at 28 points. All 50 isolated Island tests and all five simulator builds from `./scripts/build-ios.sh` passed. An iPhone 17 Pro simulator preview with sample Writer content showed clearance around the clock and battery and retained the compact capsule. Physical device acceptance was not run.

The initial `./scripts/check.sh` run failed to compile the unrelated CaptionPresentationTests expressionSnapshot call. The repeat passed 28 script tests and formatting. The full Swift suite was still queued behind another SwiftPM run at the time of this record.
