# Assistant input recovery validation

The [input recovery requirements](../completed/Assistant-Input-Recovery.md) cover failed batch retry and listening revocation. On 2026-12-17 the working tree based on `6fc656a5` was checked on macOS 27.2.1 with Xcode 27.2 (27B52) and Swift 6.4.2. The [Assistant input tests](../../Tests/Agents/Assistant/InputDecisionTests.swift) use scripted Chat, speech synthesis and execution feedback.

## Reproduction

A failing Chat provider retained 32 final transcripts as a single queue entry. The old counter showed one waiting entry and zero Decisions. The next transcript failed admission before another provider attempt. A listening toggle left the batch intact.

An isolated worker replay with the fix reported 32 waiting inputs and attempted the provider again on the 33rd. With two scripted preparation failures, the second attempt first reported the provider failure, then rejected the temporary member. The next attempt completed 33 inputs and left only the rejected member in the failed state. A separate toggle run discarded the 32 inputs and admitted speech from the new capture.

In an additional stress replay, 135 consecutive provider binding failures left a single batch of 32 inputs. The next listening stop reported zero queued inputs. Fresh speech after restart triggered attempt 136.

A replay using temporary SQLite storage returned zero messages after each preparation failure. Successful retry produced one turn with one model request and 33 members. The recorded request contained the divider and input 34, and excluded input 33. Repeating the run with a listening stop and restart before input 34 produced one turn containing only the new member.

## Engineering checks

The initial listening tests still expected old queued text to survive revocation in seven cases. The revised cases check cancellation and fresh admission, with a separate stale-policy case. An initial retry test also lacked the speech output needed to finish its simulated reply. The first full check used that earlier test binary and was stopped after the two completion failures. The revised test supplies synthetic audio handles and checks every completed member.

The focused Swift test run passed all nine tests, including the two retry branches, late provider failure after stop, independent session preservation, manual speaking recovery, all eight listening interruption scenarios, and Decision cancellation.

The final `./scripts/check.sh` exited successfully. It reported 29 Python check tests, 2,158 regular Swift tests and 224 live runtime tests passing. Formatting, module boundaries and property lists passed. The macOS native presentation log showed ten passes and stopped reporting at the start of the first Web test. An isolated run of `NativePresentationTests.web` from the same compiled UI test bundle passed all four Web tests.

## Builds and offline checks

- `./scripts/build-ios.sh` passed all five iOS Simulator schemes. It verified 57 Agent assets across six role packages, embedded Live Activity configuration and English and Simplified Chinese resources.
- `python3 -m unittest discover -s experiments/assistant -p 'test_*.py'` passed all 54 offline tests.

## Acceptance boundaries

No real-model experiment, native iOS gesture test or physical-device installation or acceptance run was performed for this fix. On-device verification should exercise a failing provider, inspect both queue counters, restore the provider and retry, then repeat the failure and long-press to close and reopen listening. Previously recorded runtime issues should remain visible.
