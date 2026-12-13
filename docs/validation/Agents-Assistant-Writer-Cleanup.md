# Agents Assistant and Writer structure cleanup validation

Date: 2026-12-10.

## Scope

The [plan](../requirements/technical/Agents-Assistant-Writer-Cleanup.md) covers dead-code removal, file naming, concern-based file splits and prompt key cleanup in Assistant, Writer, the Agents root and Support. It changes no runtime behavior. The deferred items listed in the plan were not attempted.

## Static checks

| Check | Result |
| --- | --- |
| `swift format lint --strict --recursive MobileHarness Tests Macros Package.swift` | Passed |
| `python3 scripts/checks/check-modelkit-boundaries.py` | Passed after updating the renamed Writer and Support sources in its allowlists |
| `python3 -m unittest discover -s scripts/checks -p 'test_*.py'` | Passed |
| `plutil -lint MobileHarness.xcodeproj/project.pbxproj` | Passed |
| Prompt resources: key and `{{placeholder}}` parity between English and Simplified Chinese; every key referenced by Swift | Passed; `format.*` and `control.*` keys are referenced through a computed suffix |

## Builds

| Build | Result |
| --- | --- |
| `swift build --build-tests` (full Xcode toolchain) | Passed |
| `./scripts/build-ios.sh` | Passed (iOS Simulator) |

## Automated tests

`swift test --skip "LiveRuntimeTests|NativePresentationTests"` was run on the unmodified tree and after the changes. Both runs report failures in the same flaky group, and the failing set differs between runs of the same tree:

| Run | Failing tests |
| --- | --- |
| Before changes | `agentProtocolFailureProjectsShortToastFullDetailAndCorrelation`, `cancellationPersistsReceivedTextBeforeStoppingProducer`, `executionFailureObservationIsIndependentAndBounded`, `gatewaySendTimeoutCancelsReceiverAndReleasesCapacity`, `isolatedWakeAcknowledgementDispatchesAsSoonAsInterruptionCleanupSettles`, `scheduledNodeOrdersActionsWhileDirectToolsRunConcurrently`, `specialistPauseJoinsInferenceWhenChildCancellationDeliveryFails`, `speechRecognitionSnapshotToastPreservesDetailedRecordAndInput`, `spokenStopUsesTheDecisionResult` |
| After the Assistant input split | `cancellationPersistsReceivedTextBeforeStoppingProducer`, `isolatedWakeAcknowledgementDispatchesAsSoonAsInterruptionCleanupSettles`, `quietAndInterruptReadTheSameDecisionSelection`, `quietUsesTheSelectedCloudDecision`, `scheduledNodeOrdersActionsWhileDirectToolsRunConcurrently`, `spokenStopUsesTheDecisionResult` |
| After the file splits and renames | `cancellationPersistsReceivedTextBeforeStoppingProducer`, `gatewaySendTimeoutCancelsReceiverAndReleasesCapacity`, `quietUsesTheSelectedCloudDecision`, `scheduledNodeOrdersActionsWhileDirectToolsRunConcurrently`, `specialistPauseJoinsInferenceWhenChildCancellationDeliveryFails`, `speechRecognitionFailureReportsAndNextUtteranceStillPublishes`, `speechRecognitionSnapshotToastPreservesDetailedRecordAndInput`, `spokenStopUsesTheDecisionResult`, `writerAllTerminalStatesEndAndCannotResurrect` |

The failures are timing-sensitive expectations and timeouts under the parallel full-suite load. The failing group changes from run to run, and every failing test passed when re-run alone with `swift test --filter` on the final tree. The unmodified tree also fails nine tests, so these failures are not attributed to the changes.

Serial runs (`swift test --no-parallel --skip "LiveRuntimeTests|NativePresentationTests"`) of the final tree reported one failure twice, `assistantPhotographyForegroundTasksPersistThroughSQLite` (`agent.error: conflict` from a concurrent context update), and no failure in the last run after the follow-on extractions. The same test also failed in a serial run of the unmodified commit (`d7ebd234`, built in a separate worktree), so it is intermittent before these changes. It passed 15 of 15 runs alone and in repeated serial runs of its owning `AgentTaskSkillTests` suite.

`./scripts/check.sh` was not run end to end because its test phase exits non-zero on the same flaky group; its individual static, build and test steps are recorded above.

## Direct Assistant interruption (review 07, 2026-12-13)

The ten focused regressions passed with fixture models. They cover direct cancellation while paused and full, task retention, session isolation, joined Actions and Tool cancellation, local message rejection and Gateway authorization. The strengthened publication test initially failed because its receiver lacked a bound endpoint. Binding the endpoints confirmed that Assistant admitted the authorized request and recognized a replay.

An earlier full run timed out on scheduler seed 38. All 64 seeds passed in isolation and in the final run. The final `./scripts/check.sh` passed both Swift phases, 27 offline Python checks, architecture checks, formatting and plist validation. `./scripts/build-ios.sh` passed all five simulator schemes and resource verification. Research-tool regressions, real-model experiments, manual UI and device acceptance were outside this run.

## Not covered

No real-model experiment, native UI acceptance or physical-device run was performed. Fixture-based Assistant and Writer tests exercise the changed code paths with stub models.
