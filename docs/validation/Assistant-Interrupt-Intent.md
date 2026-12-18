# Assistant interruption intent validation

## Model replay on 2026-12-18

The [plan](../completed/Assistant-Interrupt-Intent.md) covers a false negative during an active reply. These independent Python runs used Chinese text and synthetic assistant replies, including an empty reply. The original device reply was unavailable. The first three cases reproduce the reported words. Each row ran once without warmups. Labels stayed outside the model input.

| Provider and wording | Stops recognized | Non-stops correctly rejected | Total correct |
| --- | --- | --- | --- |
| [DeepSeek original](../../experiments/decision/results/interrupt-deepseek-1214-2026-12-18.json) | 0/6 | 6/6 | 6/12 |
| DeepSeek first revision, same file | 6/6 | 4/6 | 10/12 |
| [DeepSeek final Chat prompt](../../experiments/decision/results/interrupt-deepseek-1214-refined-2026-12-18.json) | 11/11 | 9/10 | 20/21 |
| [Vela 3 Fast original](../../experiments/decision/results/interrupt-vela3-repeat-2026-12-18.json) | 6/11 | 4/10 | 10/21 |
| Vela 3 Fast with the Chat wording, same file | 4/11 | 10/10 | 14/21 |
| [Vela 3 Fast compact native question](../../experiments/decision/results/interrupt-vela3-short-2026-12-18.json) | 7/11 | 8/10 | 15/21 |

DeepSeek used the configured Aliyun Responses endpoint with deepseek-v4.1-flash-1214, streaming enabled, thinking disabled, temperature zero and a 128-token output limit. The probe used the ChatDecision single user message and required a completed bare Boolean. The first revision returned an object for a plain correction and misclassified reported speech. The final wording passed all 12 original cases. In the nine additional cases it treated “小明你别讲了” as addressing the assistant. The probe expected a different addressee and supplied no assistant name. The three reported stop requests all returned true.

The local run used the [pinned Vela 3 Fast artifact](../../experiments/decision/benchmark/vela-model.json) through the Python Core AI adapter on macOS. The first [sandbox run](../../experiments/decision/results/interrupt-vela3-refined-2026-12-18.json) terminated before a result. The repeat ran outside the sandbox. The short-question comparison retained four variants. The selected simple variant tied direct at 15/21 with fewer false interruptions (two versus five) and recognized all three reported stops. It missed four other requests including a request to wait. The other two variants scored 13/21 and 15/21 respectively for short and single.

All 21 final cases were checked against the packaged Chinese template source for each route. These small development samples were used to select wording. They cannot estimate general accuracy. They exclude ASR, application deadlines, target retirement, playback and device latency. English and other providers were not evaluated with real models.

## Engineering and research checks

The first focused build encountered a concurrent PromptTree signature change and the first repository check stopped on Actions formatting. The rerun passed all eight focused Swift tests, including three long-context Chinese inputs through a scripted streaming Chat provider. Scripted ASR, playback and keyword tests verified a single target-bound interruption, cleanup and protection of the next reply. The full scripts/check.sh passed with the default opt-in skips. All five simulator schemes in scripts/build-ios.sh passed, including Agent bundle and localization verification. The isolated source copy also passed Swift formatting and module boundary checks.

All 14 Decision research-tool regressions passed under Python 3.12 with NumPy. The full research suite had 82 passes, one skip and one failure. The existing [legacy Swift probe](../../experiments/legacy/results/qwen35-mlx-2026-09-25/Qwen35Probe.swift) fails the Python-only boundary check. The initial system Python run also lacked NumPy. No real microphone, native UI or physical-device playback test was run.
