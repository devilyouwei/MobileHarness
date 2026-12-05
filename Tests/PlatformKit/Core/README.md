# Native capability tests

[PlatformStateTests.swift](PlatformStateTests.swift) covers typed clock readings, nonfinite date rejection, latest network generation fencing and passive audio interruption values. Public State formatting, clock timezone/DST interpretation and diagnostic Nodes are covered by [Actions authoring tests](../../Actions/Contracts/ActionAuthoringTests.swift).

[PlatformContainerTests.swift](PlatformContainerTests.swift) covers native admission, invalidation and joined shutdown, plus memory-warning coalescing, survival across foreground suspension and listener termination using an injected NotificationCenter. Actual native hardware and memory-pressure effects require device acceptance.

Application root registration and GUI composition tests belong to [App](../../App/README.md). This directory owns native capability contracts without a model State registry or context serializer.
