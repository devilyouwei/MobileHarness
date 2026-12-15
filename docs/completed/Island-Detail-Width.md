# In-app Island detail width

## Implementation plan

In MobileHarness/UI/Components/Island/IslandHost.swift, remove the expanded row's 44-point collapse button and its 10-point gap. Use the same shell width, insets, indicator, spacing and optional thumbnail dimensions for text measurement and rendering. Preserve the named accessibility action, the host's tap and upward swipe gestures, and IslandState expansion preferences. System activities and cross-module interfaces remain unchanged.

Cover available text width with and without a thumbnail on phone and capped layouts in Tests/UI/Presentation/IslandStateTests.swift. Update the Island and Presentation test READMEs. Run the engineering checks and iOS builds. Native acceptance checks include tapping to expand, reading long text and swiping up to collapse.
