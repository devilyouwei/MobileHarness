# Speech workflow verification on 2026-12-13

The [implementation plan](../completed/Speech-Action-Workflows.md) covers the Speech capability tree, ordered input, output ownership and Agent wiring.

## Engineering checks

The boundary guard, 27 script regression checks and strict Swift formatting passed. Earlier checks caught misplaced neutral observation types and missing catalog keys. They now compile in FunctionContracts and each Speech node owns its bilingual member descriptions.

The initial pause implementation lost logical admission for an input fixture without native hardware. Both variants of speechRolesOwnIndependentIslandsAndJoinShutdown passed after the fix. A focused Swift Testing run also passed the grouped event overflow and mixed-order fixture and nativeSpeechOperationsRespectConsentSourceSessionAndGeneration. The latter binds the live node types to synthetic capture and provider fixtures. It verifies consent, source checks, stale generation rejection, recognition restart, finish and cancellation, unsupported options, job lookup and event order. These cases also passed in the full integration run.

The full integration phase reported one timeout among 1,312 tests. [ChannelSchedulerTests.swift](../../Tests/Actions/Execution/ChannelSchedulerTests.swift) exceeded 60 seconds for seed 38 in randomizedTreeSchedulesSettleAndKeepTheirOrdering. The test uses a simulated executor. The [prior event verification](Node-Events.md) recorded the same case. A separate nonparallel run of all 64 seeds from the same compiled bundle passed in 1.551 seconds. The full-run failure remains recorded.

The separate runtime phase passed all 223 tests. Project and property-list validation passed. `./scripts/check.sh` exited with status 1 due to the integration timeout.

## Builds and acceptance

`./scripts/build-ios.sh` passed all five simulator builds and verified 56 localized Action tables. No research-tool regression, real-model experiment, interactive UI acceptance or physical microphone and speaker validation was run.
