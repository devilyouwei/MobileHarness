# Assistant experiments

| File | Responsibility |
| --- | --- |
| [evaluate_qwen.py](evaluate_qwen.py) | Multi-round model evaluation with synthetic Action feedback and state-control rules. Supports configured cloud, Apple and Core AI text backends. |
| [workflow_scoring.py](workflow_scoring.py) | XML Action parsing and scoring for order, parameters, Skills and expressions. |
| [assistant-evaluation.json](assistant-evaluation.json) | Evaluation prompts, a hashed production Controls guide snapshot and a synthetic catalog. |
| [evaluate_prompts.py](evaluate_prompts.py) | System prompt matrix, raw responses and timings for separate semantic review. |
| [compare_qwen_protocols.py](compare_qwen_protocols.py) | Cloud XML, native and mixed calls with synthetic feedback. |
| [evaluate_control_tools.py](evaluate_control_tools.py) | Replays the historical XML and native Control comparison with simulated effects and per-round recording. |
| [control-protocol-snapshot.json](control-protocol-snapshot.json) | Frozen localized inputs from the recorded source revision for the historical comparison. |
| [evaluate_wait.py](evaluate_wait.py) | Single-round validation of wait scope, ordering, concurrency and delay on synthetic timelines. |
| [wait-prompt.json](wait-prompt.json) | Hashed production English prompt snapshot and a manually authored wait catalog. |
| [evaluate_action_tree.py](evaluate_action_tree.py) | Multi-turn Action-tree evaluation with simulated host, shared System variables per case, mount auto-unload and ReAct observations; options include `--snapshot`, `--render`, `--rescore`, `--resume`. |
| [action_prompt.py](action_prompt.py) and [action_calls.py](action_calls.py) | Prompt assembly and mount simulation; parser and Channel scheduler ports. Only load and unload are local to a mount. Set and unset run on the root Channel. |
| [action-tree-snapshot.json](action-tree-snapshot.json) | Source-revision snapshot with documented System, Expression and XML discovery updates for the default simulation. The host indexes all recorded Action signatures once per case. Selection limits prompt content and usage credit. The catalog resolves the persistent expression choices from the temporary Action plus `clear` in both languages. Dated baselines remain frozen. |
| [evaluate_handoff.py](evaluate_handoff.py) | Assistant to Writer chains using the `experiments/writer` abstraction. |
| [test_action_tree.py](test_action_tree.py) | Offline tests for the parser, scheduler and mount ports. |
| [gemma-model.json](gemma-model.json) | Local Gemma Core AI graph, tokenizer and PLE configuration. |
| [datasets](datasets/README.md) and [results](results/README.md) | Case inputs and raw results. |

## Control protocol comparison

The runner reads the frozen Simplified Chinese role, protocols, Control declarations, state templates, Skill resources, delegation description and Action documentation. It records the snapshot revision and the original input hashes. The simulated conversation starts with BasicInteraction and can expand HistoryQuery. The mixed variant puts the experimental Control declarations in provider tool schemas, while both variants retain the same XML business Actions. The runner scores syntax, arguments, ordering, same-response coexistence and feedback-dependent continuation. All state and execution effects in this experiment are synthetic.

```bash
python3 experiments/assistant/evaluate_control_tools.py --output experiments/assistant/results/control-tools-<date>.json
python3 experiments/assistant/evaluate_control_tools.py --explicit-path-only --output experiments/assistant/results/control-tools-explicit-path-<date>.json
python3 experiments/assistant/evaluate_control_tools.py --xml-regression --repeats 3 \
  --output experiments/assistant/results/control-xml-regression-<date>.json
python3 experiments/assistant/evaluate_wait.py --model qwen3.8-flash --repeats 3   --output experiments/assistant/results/wait-prompt-qwen3.8-flash-<date>.json
python3 experiments/assistant/evaluate_qwen.py --config /path/to/model-config.json   --cases plain-chat --output experiments/assistant/results/chat-new.json
```

The explicit-path follow-up supplies the otherwise undisclosed state path in the user input. The XML regression repeats the two original failures and checks ordinary listening shutdown and expression. Case labels are used by the scorer. Synthetic feedback and replay differ from App runtime execution. Request counts and timeouts are bounded. Small real Assistant and Gateway communication checks belong in [Tests/Agents/Assistant](../../Tests/Agents/Assistant/README.md).

Run offline regressions independently with `python3 -m unittest discover -s experiments/assistant -p "test_*.py"`.
