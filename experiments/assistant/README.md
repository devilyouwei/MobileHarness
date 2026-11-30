# Assistant experiments

| File | Responsibility |
| --- | --- |
| [evaluate_qwen.py](evaluate_qwen.py) | Multi-round model evaluation with synthetic Action feedback and state-control rules. Supports configured cloud, Apple and Core AI text backends. |
| [workflow_scoring.py](workflow_scoring.py) | XML Action parsing and scoring for order, parameters, Skills and expressions. |
| [assistant-evaluation.json](assistant-evaluation.json) | Evaluation prompts, a hashed production Controls guide snapshot and a synthetic catalog. |
| [evaluate_prompts.py](evaluate_prompts.py) | System prompt matrix, raw responses and timings for separate semantic review. |
| [compare_qwen_protocols.py](compare_qwen_protocols.py) | Cloud XML, native and mixed calls with synthetic feedback. |
| [evaluate_control_tools.py](evaluate_control_tools.py) | Compares current XML Controls with native Controls while retaining XML Actions. Reconstructs the Assistant request in Python from localized App resources, simulates selected Control effects and records per-round output and usage. |
| [evaluate_wait.py](evaluate_wait.py) | Single-round validation of wait scope, ordering, concurrency and delay on synthetic timelines. |
| [wait-prompt.json](wait-prompt.json) | Hashed production English prompt snapshot and a manually authored wait catalog. |
| [gemma-model.json](gemma-model.json) | Local Gemma Core AI graph, tokenizer and PLE configuration. |
| [datasets](datasets/README.md) and [results](results/README.md) | Case inputs and raw results. |

## Control protocol comparison

The runner reads the current Simplified Chinese role, input/output protocol, Control declarations and guidance, state templates, Skill registry and instructions, delegation description and Action localization. It reconstructs the stable system prompt and fresh state message, starting with BasicInteraction. HistoryQuery is the only optional Skill executed by the simulator. The mixed variant moves all Control declarations to provider tool schemas and changes the Control-specific prompt wording. Both variants retain the same XML business Actions. A bounded Responses stream supplies public model outputs. The runner scores legal syntax, expected calls and arguments, ordering, same-response coexistence and feedback-dependent continuation. Synthetic state and execution feedback never reach a device.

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
