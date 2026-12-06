# Actions-owned mount replacement

Date: 2026-12-06

## Scope

The [bounded mount requirement](../requirements/technical/Action-App-Packages.md#bounded-role-mounts) moves caller-local directory state, configuration, usage accounting and context maintenance into Actions. Agents forwards configuration, identity and requests through a thin adapter. It has no usage callbacks, model-round aging or eviction switches.

The replacement window advances on Actions context publication. Successful scheduled admission records usage once per admission ticket. Direct Tool calls remain independent. Tests use synthetic handlers and trees; they do not establish real-model behavior, native UI rendering or physical-device acceptance.

## Validation

- Initial direct `swift test` attempt failed because the selected command-line toolchain could not process the UI string catalog. Subsequent runs explicitly selected full Xcode.
- Initial tree/session run passed 25 tests. The new Shell regression initially had a missing `try` in a test macro, then used a fixture path absent from the compiled host tree and a function without reflected declaration metadata. These test setup errors were corrected; the regression now binds a real installed Expression path and declaration to an inert handler.
- Final tree/session/configuration and repeated-load regressions: 27 tests passed. The actual ActionsContainer/Shell usage test passed separately.
- `./scripts/check.sh`: boundary checks, 22 Python engineering tests, formatting and plist validation passed. AppWorkflowTests passed 206 tests; the isolated native runtime phase passed 223 tests. The parallel IntegrationTests phase failed with 17 issues across six test functions (including the corrected fixture). Other test targets passed.
- Targeted rerun: the corrected Shell test and four affected timing-sensitive test functions passed. The history cancellation test failed again in that grouped rerun, then passed alone in 0.049 seconds. The full parallel run remains recorded as failed; isolated reruns do not rewrite its result.
- `./scripts/build-ios.sh`: passed all five schemes (MobileHarnessSimulator, ModelKitRuntime, ModelKitNemotron, ModelKitSilero and ModelKitAppleLLM), including application resource verification.
- Research-tool regressions, real-model experiments, native UI and physical-device acceptance: not run.

## Earlier implementation evidence

Before this ownership correction, the implementation recorded 28 focused Swift tests, production-composition simulator acceptance and five simulator builds as passing. Its parallel engineering run failed 12 cases, which passed in an isolated serial rerun; shared serial IntegrationTests, AppWorkflowTests and 223 native-runtime tests also passed. Those results describe the earlier Agent-coupled implementation and do not substitute for this revision's checks.

## Parallel failure disposition

| Test | Follow-up |
| --- | --- |
| actionsOwnMountUsageAtShellAdmission | Corrected fixture path and missing declaration; passed. |
| quietEpisodeEnablesListeningOnExitAndRecordsEveryJudgment | Passed targeted rerun. |
| speechRecognitionFailureReportsAndNextUtteranceStillPublishes | Both parameter cases passed targeted rerun. |
| isolatedWakeAcknowledgementDispatchesAsSoonAsInterruptionCleanupSettles | All seven parameter cases passed targeted rerun. |
| twoInterruptSignalsForOneReplyCancelOnlyOnceAndKeepBothInputs | Passed targeted rerun. |
| cancellationPersistsReceivedTextBeforeStoppingProducer | Failed grouped rerun; passed alone. |

## Consumer documentation and residual cleanup

Removed the obsolete round binding in AssistantChatEmission and the unused Synchronization import in RuntimeTests. Unrelated execution-feedback edits in the shared working tree were preserved. Agent documentation now describes context consumption, provider adaptation and normal call forwarding; replacement policy and directory behavior remain documented with Actions. Stale claims that AgentActionsContext stores the tree were corrected.

The cleanup verification reran the repository check. Its ordinary IntegrationTests phase reported one issue in cancellationPersistsReceivedTextBeforeStoppingProducer; the other tests passed, including 33 function-contract tests and 206 AppWorkflowTests. The isolated native phase passed all 223 tests. The history cancellation case passed alone in 0.041 seconds. Boundary checks, script tests, formatting and plist validation passed. The parallel check remains recorded as failed; the iOS rebuild passed all five schemes and application resource verification.

## Restored Action-hit accounting

The temporary load-only interpretation was withdrawn. Accepted scheduled calls again update already-loaded dynamic selections; startup-resident and unloaded nodes remain outside replacement accounting. No extra business Action is invoked to measure usage. No Agents files were edited during this correction.

The focused run passed 27 tree/session tests and the actual Shell admission regression. The full repository check failed: the ordinary IntegrationTests phase reported 13 issues across gatewaySendTimeoutCancelsReceiverAndReleasesCapacity, isolatedWakeAcknowledgementDispatchesAsSoonAsInterruptionCleanupSettles, cancellationPersistsReceivedTextBeforeStoppingProducer, outputOverflowFailsAgent and scheduledNodeOrdersActionsWhileDirectToolsRunConcurrently. These failures are retained without claiming an established cause. The isolated native phase passed 223 tests; AppWorkflowTests passed 206 tests. Boundary checks, 22 Python regressions, formatting and plist checks passed. Real-model, research-tool and physical-device acceptance were not run.

The restoration build passed all five simulator schemes and application resource checks. The subsequent design discussion made no further code changes: capacity is a node-count policy, not a token-budget policy. The current implementation specifically counts distinct dynamic selections, rather than every expanded descendant in the visible tree; the developer confirmed that each distinct dynamic load path is one node for capacity purposes.

## Parent and child unload acceptance before exact-path unification

The new fixture loads both Notes and Notes.Files. After seven context publications, it records a hit on the child Action and branches from the same mount. On the eighth publication the parent expires. The sampled Markdown retains the parent heading, summary and load hint and the child Action, sampled State and guide. The parent Action, State and guide disappear, and the callable catalog contains only the child Action. Explicit parent unload instead restores the initial Markdown and empties the callable catalog. Reloading just the parent exposes only its own Action.

The focused run passed 28 tree/session tests and the Shell admission regression. Existing cases cover the ninth distinct load, startup residency, repeated load, stale admissions, independent sessions and direct Tool execution. The ordinary repository integration phase failed one of 1,266 tests: cancellationPersistsReceivedTextBeforeStoppingProducer at ConversationHistoryTests.swift:433. The 34 function-contract tests and 206 application workflow tests passed. No size-weight comparison or policy change was part of this acceptance.

The isolated native phase passed all 223 tests. The history cancellation case passed when rerun alone in 0.047 seconds. The overall repository check remains failed; the boundary, formatting, plist and 22 Python checks passed. All five iOS simulator schemes and package resource checks passed. Research-tool regressions, real-model runs and physical-device acceptance were not run.

## Prompt size tie-breaker replay

Run `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --filter promptWeightReplay` to compare both policies with the same directory, operations and fixed State values. Two slots make the third load cause pressure. A and C return one-character strings, B returns 160 copies of a three-byte Unicode character, and their declaration shapes are identical. Each trace publishes three snapshots. Count a short reload when an evicted path is requested again within eight publications.

| Final request | Mean UTF-8 bytes, recency | Mean UTF-8 bytes, promptBytes | Short reloads, recency | Short reloads, promptBytes |
| --- | ---: | ---: | ---: | ---: |
| Revisit A | 653.33 | 493.67 | 1 | 0 |
| Revisit B | 813.00 | 653.33 | 0 | 1 |

Weighting reduced average size in both traces. Revisiting B increased short reloads, so these fixtures support keeping the policy opt-in. A successful admission on B before pressure preserved it under the weighted policy. Read counters remained unchanged during pressure replacement. The overlap fixture retained the large child shared with the incoming selection and evicted the sibling whose removal actually released more bytes. These synthetic traces establish policy behavior; representative production traces would be needed to recommend changing the default.

Engineering verification: 36 function-contract tests, 206 app workflow tests and 223 isolated native tests passed. The full check exited 1 after the ordinary 1,266-test integration phase reported failures in cancellationPersistsReceivedTextBeforeStoppingProducer and twoInterruptSignalsForOneReplyCancelOnlyOnceAndKeepBothInputs. Each passed on its own rerun (0.058 s and 0.087 s respectively). The five iOS simulator schemes and packaged resource checks passed. No real-model, research-tool or physical-device evaluation was run.

## Mounted prompt snapshot and eviction queries

The snapshot fixture covers unbounded and two-slot mounts, localized headings, a sampled multibyte State and a media reference. It compares the UTF-8 count with the actual Markdown for full, overlapping, disjoint, exact-member and simulated-release queries. Unloading the live tree leaves the snapshot intact. The same prepared publication yields the correct role and language; using it under another role fails. State read counters are unchanged by all queries. The two weighted replays retained their previous measurements and the incoming-child overlap case passed after eviction started using the shared measurement operation.

The ordinary full check passed all 37 function-contract and 206 app workflow tests. Its parallel integration phase reported 28 issues in 1,266 tests across nine functions related to Agent decisions, history cancellation, overflow, photography timing and scheduled/direct ordering. No real-model or physical-device acceptance was attempted.

All nine failing functions passed in the targeted serial rerun, including all parameter cases. The snapshot, weighted replay and shared-child fixtures also passed on the final compiled sources. All 223 isolated native tests and five simulator schemes passed, including packaged resource checks. The full parallel check remains recorded as failed.

## Exact-path unload

The updated parent/child regression starts from the same mount for idle eviction and explicit unload. Both produce identical sampled Markdown and retain only the independently loaded child Action in the callable catalog. Releasing the child then restores the initial directory. The exact-member tests cover Actions and States still supplied by an expanded parent. The focused serial run passed 40 tests across the mount and integration targets.

## Optional recursive unload

The System command regression uses the registered mount control to check omitted, false, true and invalid recursive values. It covers an independently loaded child and leaf, a sibling sharing a name prefix, a separate caller mount and startup residency. The final Actions-focused serial run passed 98 tests. In the full check, four parallel integration tests failed (speech stop classification, partial reply cancellation, duplicate interrupts and scheduled versus direct call ordering). All four passed on isolated rerun. The 223-test native phase and all five simulator builds passed. No real-model or physical-device run was performed.
