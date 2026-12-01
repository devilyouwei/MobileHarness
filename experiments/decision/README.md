# Decision experiments

The [Decision runner](evaluate_decision.py) runs frozen choices, Boolean questions, multi-question requests and text classification directly from Python. Admission, queuing, fallback and application deadlines belong to the app.

```bash
python3 experiments/decision/evaluate_decision.py --model d3-edge \
  --input experiments/decision/datasets/decision-prompt-optimization-input-2026-11-16.json \
  --output experiments/decision/results/prompt-d3-new.json
python3 experiments/decision/evaluate_decision.py --config experiments/decision/apple-model.json \
  --input experiments/decision/datasets/gemma-decision-cases.json \
  --output experiments/decision/results/apple-new.json
```

- `--model` selects d3-edge, vela3-fast, vela31-fast or laya. The native Python readout verifies pinned artifact hashes in `--models-root`, which defaults to Models. [Decision models](decision_models.py)
- `--config` selects the Apple system model, a Core AI generative model or a cloud text endpoint. The strict label parser rejects explanatory text. [Gemma configuration](../assistant/gemma-model.json)
- `--limit` bounds a diagnostic run. Warmups are excluded from the sample. Each case has a timeout. Multi-question cases run in both question orders and retain per-question probabilities. Timing covers model evaluation.
- Frozen `request/native` inputs retain their original structure. Python builds experimental prompts for business and language scenarios. Compare those renderings separately from historical Swift prompts.
- Inputs, raw outputs and the fixed comparison matrices each have a task owner. [Datasets](datasets/README.md) · [Results](results/README.md) · [Benchmark](benchmark/README.md)
- Historical prompt snapshots are independent of application resources. Engineering tests verify the current app prompt construction. [Historical prompts](historical-prompts.json)

## Quiet exit

The [quiet-exit runner](evaluate_quiet_exit.py) evaluates the decision to leave quiet mode from the latest utterance. Apple and cloud generative backends use system and user messages and answer exit or stay. Native Decision backends use the corresponding Boolean query. The cloud configuration reads its key from an environment variable, defaulting to `EXPERIMENT_API_KEY`. Configure the endpoint in a local copy as needed. [Historical cases](datasets/quiet-exit-cases-2026-11-23.json) · [Frozen prompts](quiet-exit-prompts.json) · [Cloud configuration](quiet-cloud-model.json)

```bash
python3 experiments/decision/evaluate_quiet_exit.py --model laya --output experiments/decision/results/quiet-exit-laya-DATE.json
python3 experiments/decision/evaluate_quiet_exit.py --config experiments/decision/apple-model.json --output experiments/decision/results/quiet-exit-apple-system-DATE.json
python3 experiments/decision/evaluate_quiet_exit.py --config experiments/decision/quiet-cloud-model.json --output experiments/decision/results/quiet-exit-qwen3-8-flash-DATE.json
```

Reports include aggregate `metrics` and separate English and Chinese `metricsByLanguage`. The short prompt file uses one user-message template. The simplified prompt variant uses a Boolean answer with true or false on generative backends.

Version 2 distinguishes unconditional wake from a semantic agreement. Generative backends return a single verdict and native backends evaluate a Boolean query with the same evidence. Unconditional input contains the latest utterance. Agreements use `latestUtterance` and `wakeCondition`. The experiment covers semantic agreements, while the historical app version handled the `literal:` prefix directly. [Version 2 prompts](quiet-exit-current-prompts-2026-11-25.json)

```bash
python3 experiments/decision/evaluate_quiet_exit.py --model d3-edge \
  --input experiments/decision/datasets/quiet-exit-current-cases-2026-11-25.json \
  --prompts experiments/decision/quiet-exit-current-prompts-2026-11-25.json \
  --limit 64 --warmup 2 --timeout 30 \
  --output experiments/decision/results/quiet-exit-current-d3-edge-rerun.json
```

[Version 2 comparison](../../docs/validation/Quiet-Exit-Decision-2026-11-25.md) · [Historical evaluation](../../docs/validation/Quiet-Exit-Evaluation.md) · [Offline regressions](test_evaluate_quiet_exit.py)

## Zipformer interruption replay

The [keyword runner](evaluate_zipformer_kws.py) replays externally supplied frozen 16 kHz PCM with the experiment vocabulary. The Core ML provider runs three published FP32 ML Programs and the Hugging Mac streaming host. First use downloads the pinned artifacts. Later runs verify and reuse the local copy. Dependencies are NumPy, coremltools 9.0 and kaldi-native-fbank 1.23.3. [Pinned release](zipformer-coreml-model.json) · [Model artifacts](../../Models/README.md)

```bash
python3 experiments/decision/evaluate_zipformer_kws.py \
  --input /path/to/frozen-zipformer-audio.zip \
  --provider coreml --chunk 8 --blanks 0 \
  --output experiments/decision/results/zipformer-hugging-mac-coreml-rerun.json
```

Core ML defaults to CPU_ONLY and accepts ALL for comparison. A local model directory must pass the same per-file checks. Hit latency uses the audio timeline. Decode P95 measures processing of PCM packets that trigger an encoder window. [Release replay](../../docs/validation/Zipformer-Hugging-Mac-Release.md)

Historical CPU and Core ML EP comparisons use sherpa-onnx 2.0.3 with the 2025-12-20 model and chunk sizes 8 and 16. [Core ML comparison](../../docs/validation/Zipformer-Apple-CoreML-Comparison-2026-11-25.md)

The [tuning runner](tune_zipformer_interrupt.py) evaluates chunking, recognition confidence and onset gates on development or held-out cases. The [tail scorer](score_zipformer_interrupt_tail.py) recomputes silence gates and end-of-phrase latency from captured runs. Pinned historical ONNX weights, vocabulary and configuration identify the observer candidate. [Observer configuration](zipformer-interrupt-observer-2026-11-25.json) · [Configuration evaluation](../../docs/validation/Zipformer-Interrupt-Config-2026-11-25.md)

[Validation reports](../../docs/validation/README.md) record methods and findings, distinguishing offline runner regressions from real-model measurements.

## Personal wake-name replay

Generate the synthetic enrollment, development and held-out WAVs with the macOS voices listed in the fixture generator. Pass the resulting manifest to the encoder-only CPU runner. Each recording has its own streaming cache. Only enrollment uses a padded endpoint. A live test can trigger only on an encoder window available by the end of the recording. Per-case results include the peak score, first crossing, negative exposure and a name-end timestamp for isolated names. [Validation and limitations](../../docs/validation/Assistant-Wake-Name.md)

```bash
python3 experiments/decision/generate_wake_name_fixture.py --output /tmp/wake-name-samples
python3 experiments/decision/evaluate_wake_name.py --input /tmp/wake-name-samples/input.json --output experiments/decision/results/wake-name-local-run.json
```
