# In-app Island expansion spring

## Implementation plan

In MobileHarness/UI/Components/Island/IslandHost.swift start each new detail opening from the visible backdrop in scene coordinates. Fit the clipping shell to that rectangle before animating the shell and glass together. Keep the header anchored and the final text width and layout reservation stable. Use a lightly underdamped UIKit spring for the opening only. Preserve the existing interruption, completion, compact, replacement, collapse and Reduce Motion paths. No change to IslandState, system Live Activities or cross-module interfaces.

Update the Island and Presentation test READMEs. Cover compact and interrupted opening geometry, anchored header coordinates beyond the target and hit testing in Tests/UI/Presentation/IslandStateTests.swift. Run check.sh and build-ios.sh. Perceived motion and physical touch require native acceptance.
