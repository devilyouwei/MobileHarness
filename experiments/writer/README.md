# Writer experiments

[evaluate_writer.py](evaluate_writer.py) runs model cases against synthetic workspace tools in [workspace.py](workspace.py). It does not launch the App, Gateway or SQLite. [writer-evaluation.json](writer-evaluation.json) owns the default prompt. [Datasets](datasets/README.md) owns goals, seeds and private scoring assertions. [Results](results/README.md) owns the raw requests, responses and per-case outcomes.

Run a single case with a model configuration and a new output file. Each case defaults to 24 requests and 300 seconds. For a paired Qwen repair comparison, run R01-start-button-repair twice with the same configuration, input and budget, changing only --qwen-thinking off/on and the output path. The runner records the setting in provenance. Set WRITER_CHROMIUM_CHANNEL=chrome to use installed Chrome with Playwright. Keep each timeout or provider failure in the report.

```bash
python3 experiments/writer/evaluate_writer.py --config /path/to/model-config.json \
  --cases R01-start-button-repair --qwen-thinking off --output experiments/writer/results/repair-off.json
```

[render_review.py](render_review.py) checks actual DOM output and clicks the fixture button using Chromium. Missing browser dependencies fail the affected case explicitly. Synthetic tools and browser checks do not establish App WebKit or device acceptance. [Writer tests](../../Tests/Agents/Writer/README.md) cover native App interfaces. Run offline regressions independently with `python3 -m unittest discover -s experiments/writer -p "test_*.py"`.
