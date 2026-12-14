# Vision Action ownership validation

The [live migration](../requirements/technical/Vision-Action-Ownership.md) moves native frame handling to [Vision](../../MobileHarness/Actions/Tree/Vision/README.md). [VisionPerception](../../MobileHarness/Agents/VisionPerception/README.md) consumes paired semantic results and issues authorized Tools.

## Host comparison

Run from the repository root using the full Xcode toolchain, with the corresponding Swift test products already built.

```sh
/usr/bin/time -l swift test --skip-build --no-parallel --filter 'vision|Vision|[pP]ose|[gG]aze|[cC]amera|[pP]hotograph|[mM]ediaTransport'
```

| Working tree | Passed | Wall seconds | User seconds | System seconds | Maximum RSS bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Before moving live inference | 190 | 79.66 | 11.91 | 5.83 | 322650112 |
| After moving live inference | 190 | 76.62 | 12.14 | 4.77 | 313704448 |

Single runs include SwiftPM, unrelated name matches, deliberately delayed test requests and synthetic camera/model fixtures. Both logs contain the same 190 distinct named pass records and five opt-in skips across seven test starts. Counting individual records avoids missing the twelve camera tests whose product summary was absent. The second run preceded a test-only change to exercise generic image rejection on the production role and await worker completion explicitly. The comparison does not isolate detector cost, measure device FPS or establish a statistically significant improvement.

## Regression coverage

The first migration run exposed a synthetic frame clock ahead of its simulated admission time and an unhandled explicit expiration. The follow-up exposed a separate health classification bug. A valid but expired frame now refreshes input arrival without changing the last successful detection time. A focused run passed the cadence and health regressions and the new typed session test.

[DeviceInputTests](../../Tests/Gateway/Input/DeviceInputTests.swift) exercises typed start and stop, reading passive State, matching detected and changed Events, stale identifiers, single subscription across resume and cancellation while the camera is silent. [PhotographyPipelineTests](../../Tests/Agents/Photographer/PhotographyPipelineTests.swift) exercises bounded work, motion, freshness, failure, presentation and publication. The engineering fixtures use controlled models and synthetic pixels. Physical camera, UI rendering, actual tracking hardware and real-model throughput require independent acceptance.

## Final engineering verification

- ./scripts/check.sh exited successfully. The log contains 2280 individual Swift test pass records and 51 explicit skips. Both sequential and isolated runtime phases completed. The 28 script tests, module boundaries, formatting, project and property list checks passed.
- ./scripts/build-ios.sh exited successfully with five successful builds. Compilation still emits warnings, including redundant awaits in the vision status monitor.
- Research-tool regressions and real-model experiments were outside this engineering run. Native device UI and physical hardware acceptance were not run.
