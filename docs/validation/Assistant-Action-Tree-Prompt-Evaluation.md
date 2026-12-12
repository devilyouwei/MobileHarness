# Assistant Action-Tree Prompt Evaluation

Date: 2026-12-08. Scope: the Assistant system prompt as assembled after the Actions/Agents prompt split (role, input, output, Shell guide, Action tree, delegatable Agents, state media), exercised with real models against a simulated host. The Swift runtime is not started; the Python runner replays a frozen export of the production prompts.

## Method

- [evaluate_action_tree.py](../../experiments/assistant/evaluate_action_tree.py) replays history, sends the App's system layout, parses responses with a port of `FunctionTokenParser` ([action_calls.py](../../experiments/assistant/action_calls.py)), schedules calls with a port of the Channel scheduler, simulates the dynamic mount (8-load cap, usage window, pressure eviction) and feeds Observations back until no result needs the model.
- 43 cases in English and Simplified Chinese ([action-tree-cases.json](../../experiments/assistant/datasets/action-tree-cases.json)): Shell ordering and waits, load and unload, tree expansion and auto-unload, ReAct observations (values, failures, rejections), interruption, ASR not addressed to the assistant, delegation, peers.
- [evaluate_handoff.py](../../experiments/assistant/evaluate_handoff.py) chains Assistant to the Writer abstraction in `experiments/writer`.
- Prompt text comes from [action-tree-snapshot.json](../../experiments/assistant/action-tree-snapshot.json), regenerated from the Swift assembly. The baseline is [the pre-change snapshot](../../experiments/assistant/datasets/action-tree-snapshot-2026-12-08-baseline.json) with the same tree and States.
- Models: deepseek-v4.1-flash, qwen4-max, qwen3.8-max (temperature 0, thinking off), 2 repeats. Variants were chosen by n=5 A/B runs on affected case families before adoption.

## Result

| Run | deepseek-v4.1-flash | qwen3.8-max | qwen4-max | Total |
| --- | --- | --- | --- | --- |
| Baseline prompts | 105/172 | 130/172 | 126/172 | 361/516 |
| Final prompts (shipped) | 133/172 | 136/172 | 142/172 | 411/516 |

Run-to-run noise is roughly 5 runs per 516 (an intermediate prompt state scored 412 and 407). The delegation rewording fixed the Assistant questioning the user itself instead of delegating (`delegate-incomplete-request` 6/30 to 25/30 in an n=5 A/B; handoff `ask-then-answer` Assistant sends 6/24 to 21/24); `camera-is-not-delegated` may have lost a little. The Shell wait example uses `Expression.express` because the always-on prompt must not name Actions that are not loaded.

Raw outputs: [baseline](../../experiments/assistant/results/action-tree-final-baseline-2026-12-08.json) and [final](../../experiments/assistant/results/action-tree-final-2026-12-08.json). Earlier rounds are the other `action-tree-*` files in the same directory.

## Prompt changes adopted

- Output format forbids wrapper tags and closing tags on self-closing calls.
- Role: text starts together with Actions; speech that must finish first goes in one `wait`. The Shell guide shows a `<wait>…</wait><Camera.takePhoto/>` example.
- The collapse notice moved from the Shell guide to the Actions System guide (tree-owned behavior).
- ASR: addressed-to-me cues; not-for-me gives one Expression Action; the third consecutive expression-only reply turns speaking off.
- Delegation heading: send matching work to the Agent right away, even when details are missing; the Agent asks the user.
- English and Chinese resources were changed in parallel.

## Findings not fixed by prompts

- Native tool-call markup (`<tool_call>` from qwen4-max, DSML from deepseek) is emitted in roughly 10 to 40 percent of responses, and the parser treats it as a terminal malformed response. A counterfactual that strips wrappers raised one Chinese qwen4-max slice from 6/25 to 14/25. Recommendation: make the parser tolerate `<tool_call>` wrappers; this is outside the prompt scope.
- Models sometimes call runtime-only indicator Actions (`Expression.setLoading`, `setReplyWaiting`); this is an Actions visibility question.
- Speech-before-action, `eviction-pressure-reload` and ambiguous overheard chat remain weak, mostly on deepseek-v4.1-flash.

## Limits

- GPT-6.1 data is incomplete: the OpenAI account still returned HTTP 429 (`insufficient_quota`) after the top-up, so no final gpt-6.1-sol run exists. qwen3.8-max served as the stronger substitute.
- Handoff chains ([results](../../experiments/assistant/results/handoff-final-2026-12-08.json), 3 Assistant by 2 Writer models, 2 repeats, both languages): write-poem 13/24, open-saved-report 4/24, ask-then-answer 0/24, versus 14/24, 4/24 and 0/24 before the delegation edit. The Assistant now sends the request in most ask chains (21/24 from 6/24). Remaining failures are on the Writer side of the abstraction (finishing without editing, answering with a long question list, a strict `workspace.search` requirement) and were not tuned, because the Writer prompt was out of scope. The separate Writer regression was not rerun.
- The host, States and Writer tools are simulated; eight Writer render cases need Playwright and were not run. Results vary between runs even at temperature 0.
- No physical-device, audio or user acceptance was performed. `./scripts/build-ios.sh` passes; `./scripts/check.sh` passes except the load-sensitive `cancellationPersistsReceivedTextBeforeStoppingProducer`, which also fails without these changes.


## Serial count before every expression (2026-12-13)

On the phone, messages 2296–2298 contained no wait group in the raw model response. The first attempt at a two-step Shell example fixed the normalized request once, then missed `closed` on a repeat. The original ASR wording still produced bare numbers. The revised bilingual guide starts its example at the first declared emotion, shows the last step and explains both boundaries between consecutive steps.

The opt-in `assistantLiveCountsBeforeEachExpression` regression uses the assembled Chinese Assistant prompt, the deployed model identifier `deepseek-v4.1-flash-1017`, and the production Action Call parser. Both the original ASR wording and the explicit serial wording passed twice each on the final guide. All four responses put counts one through twelve in separate paired waits, each followed by a distinct one-shot expression. The deterministic regression also rejects an unguarded number, an omitted expression and a duplicate. This measures generated schedules; device audio and animation timing require separate playback acceptance.
