# Assistant Control protocol comparison

November 30, 2026. The Python runner assembled the Simplified Chinese Assistant model context from packaged resource sources, with synthetic State, one resident Skill and one optional Skill. It compared XML Controls with native Control declarations while keeping business Actions in XML. The runs used the configured Responses endpoint and no user history, device data or media.

| Model | XML baseline | Mixed protocol | Mean first-request input increase |
| --- | ---: | ---: | ---: |
| qwen3.8-max | 9/11 | 9/11 | 207 tokens |
| qwen4-max | 9/11 | 5/11 | 127 tokens |

The mixed responses omitted required business Actions in multiple cases. An explicit `ui.island` path allowed both models in both modes to use the returned State to choose a subsequent XML Action. The App retains XML Controls. [Main run](../../experiments/assistant/results/control-tools-2026-11-30.json) · [Explicit path follow-up](../../experiments/assistant/results/control-tools-explicit-path-2026-11-30.json)

## XML guidance follow-up

With the updated Controls guide, each model passed all three repetitions of both original XML failures with unchanged user inputs. Conditioned quiet generated just the state write. The island scenario resolved the previously undisclosed path and selected the expression from returned data. Ordinary listening shutdown passed in all six trials. The ordinary expression case passed 4/6 using an exact `happy` label. Both strict failures emitted a valid `smile` for the same broadly worded request.

The follow-up used 30 requests across 24 trials with zero transport errors. Results cover model output and the Python simulator. [XML regression run](../../experiments/assistant/results/control-xml-regression-2026-11-30.json)

## Engineering checks

The Assistant experiment suite passed all 17 offline tests. The standard engineering check stopped at its existing production catalog allowlist. The committed catalog on both the source and destination contains three additional IDs (`kokoro-82m`, `smart-turn`, `zipformer-kws`). Swift test phases did not run through that script.

All five Simulator build schemes passed under Xcode 27.2. The main App bundle passed the Agent and Skill resource, Actions localization, Live Activity and English and Simplified Chinese localization checks. No physical-device verification was performed.
