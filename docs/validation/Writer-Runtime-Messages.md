# Writer Runtime Messages Validation

Requirement: [Writer-Runtime-Messages.md](../requirements/technical/Writer-Runtime-Messages.md).

| Check | Result |
| --- | --- |
| `swift test --filter "WriterAgentTests\|WriterWorkflowTests\|WriterVimBackendTests"`: retry notices reach only the retry, advisories and transition recaps arrive as `Writer.runtime`, none enters the history, restored history carries no request-label user message, runtime block priority and budget | Passed |
| The Vim backend scripts assert one fixed and one trailing dynamic System message per request, with exactly one editor context section | Passed |
| Real-model rerun, physical device behavior | Not run |

## Writer control prompt and rolling history

The [request layout](../requirements/technical/Writer-Context-History.md) was checked with scripted ChatCapability responses and SQLite. The 12 focused Swift tests passed across three test targets. The [workflow tests](../../Tests/Agents/Writer/WriterWorkflowTests.swift) captured 84 control requests per language, verified the fixed leading System, checked that both identical amendments survived in the current goal and observed full eviction of the original User messages. A separate case exercised the byte limit and a revision received during finish. Its initial fixture returned the same update on two polls. After switching to a one-shot input queue, the test verified one update at the boundary and no premature finish.

The [Agent tests](../../Tests/Agents/Writer/WriterAgentTests.swift) exercised 19 background cases, 17 selection and completion cases, and revision recovery after deleting request logs. The [Vim test](../../Tests/Agents/Writer/WriterVimBackendTests.swift) checked earlier workspace outcomes and projected tools. Both language bundles passed resource verification. The simulator build passed for all five schemes. No additional language-model request was used for goal rewriting or summarization.

The engineering check (`./scripts/check.sh`) exited successfully, including 28 Python checks and 224 live runtime tests. The native presentation suite stopped reporting results after two passes and the start of the Metal camera case. All 12 remaining cases passed individually with `swift test --skip-build --filter`, including that case and four WebKit tests. This accounts for all 14 native cases across runs. Research-tool regressions, real-model experiments, manual UI checks and physical-device acceptance were not run for the prompt change.

## Workspace repair loop

One synthetic start-button repair was run twice with qwen4-max, temperature zero, a twelve-request limit and a 180-second case timeout. The configurations differed only in the requested thinking setting. Both runs made seven requests, changed only config.js and finished. Clicking the original button in Chromium changed the status to 运行中, with no page errors. See the [thinking-off trace](../../experiments/writer/results/20261212-start-repair-off.json) and [thinking-on trace](../../experiments/writer/results/20261212-start-repair-on.json). This single paired case does not measure relative model reliability. The synthetic runner does not exercise the production Writer control loop or iOS WebKit.

| Check | Outcome |
| --- | --- |
| Native Web and Writer regressions | Passed. A local classic script reports its path and line before navigation, including with a hidden scene. Explicit no-change, two-state and three-state cycles are recognized. A refused edit stays paired with its call ID, a read in the same batch executes, and a different repair succeeds. |
| SQLite history | Passed using a temporary database. Empty replacements and empty changed ranges do not count as edits. The failed delegation retains the render error and the recorded refusal. |
| Engineering suite (scripts/check.sh) | Failed in the full run. The App workflow group passed all 214 tests and the serial native group passed all 223. Three other tests failed in the parallel group and each passed on an isolated rerun: gatewaySendTimeoutCancelsReceiverAndReleasesCapacity, cancellationPersistsReceivedTextBeforeStoppingProducer and twoInterruptSignalsForOneReplyCancelOnlyOnceAndKeepBothInputs. |
| iOS simulator build (scripts/build-ios.sh) | All five schemes passed. |
| Offline Writer experiment runner | Both tests passed. |
| Physical-device acceptance | Not run. No device workspace or SQLite content was changed. |

## Vim command rejections

The Writer Vim backend tests replay the command forms from device execution 1742 using line 1 of a new workspace. Reading and retrying the rejected command produces a failed tool response with executed=false. A subsequent insert with the current reference succeeds and the fixture publishes the corrected file. Alternating two rejected commands ends after three failures in Tool correction. Temporary SQLite history contains three failed keys calls, with raw Vim receipts only on the two dispatched calls.

Both focused tests passed. All five simulator build schemes passed. The full engineering check failed on five Gateway and Assistant tests in its parallel phase. Each passed when run alone: gatewaySendTimeoutCancelsReceiverAndReleasesCapacity, cancellationPersistsReceivedTextBeforeStoppingProducer, interruptedReplyIsRecordedAsInterruptedAndTheInterruptingInputKeepsItsDecision, isolatedWakeAcknowledgementDispatchesAsSoonAsInterruptionCleanupSettles and spokenStopUsesTheDecisionResult. The tests use a scripted model and a fixture renderer. No research runner, real-model or physical-device replay was run for this fix.
