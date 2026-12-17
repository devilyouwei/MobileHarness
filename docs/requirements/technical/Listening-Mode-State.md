# Speaking policy and quiet mode

## Current contract

The Speech App shares `Speech.speaking` and `Speech.listening` across sessions. Apply output changes through `Speech.setSpeaking`. Disabling speaking stops playback and prevents normal Assistant Chat requests while preserving microphone consent and wake evaluation. The read-only State contains the Boolean `enabled` and an optional `wakeCondition`. The Assistant uses the same typed policy for conversation effects, with speech enabled by default. Its role descriptor carries the startup paths for Speech, while the App owns the State schema and Action documentation. See the [Speech App](../../../MobileHarness/Actions/Tree/Speech/README.md) and [Actions tree migration](Agents-Action-Tree-Migration.md).

Disabling speech admits recognition for wake evaluation. Quiet listening suppresses spoken replies, captions and peer announcements. The model can specify a wake condition. A literal condition retains the requested phrase, and a semantic condition uses the selected Decision service. Waking clears the condition and admits the same utterance once. PlatformKit and SpeechPerception supply the actual duplex capability.

## Speech capability tree and listening state

Load the Speech root in Assistant's role descriptor. Keep setSpeaking, speaking, setListening and listening at the root. Move playback commands to Speech.Playback and the read-only diagnostic snapshot to Speech.Detection.status. Preserve the internal Speech.update, Speech.prepare and Speech.runDetection addresses. Migrate playback callers, localization, fixtures and owning documentation together. Give each Node its own localization catalog in the existing Speech Resources directory. Validate optional guides by their declared scope.

setListening accepts a single enabled Boolean and forwards user intent through SpeechExecutionEndpoint to the existing VoiceSessionCoordinator and perception policy. Track enabled alongside pause and revision in the native listening state machine. The listening State reads that applied policy without starting capture. Host stops clear enabled. Policy values describe listening intent and pause, while diagnostic State describes microphone observations. Verify invalid arguments, both Boolean transitions, cancellation, root startup visibility and exact child expansion.

## Quiet-mode execution and evidence

When the model enters quiet within a request, the worker retires audio for the initiating input and lets the round settle. Native entry can join the ordinary interruption path. This avoids the cycle observed in device request `4D92C3A7-6A0F-4E06-A127-F214817F673F`, where the worker remained active while an interruption attempted to join it. The behavior contract is in [Assistant input](../../../MobileHarness/Agents/Assistant/Input/README.md#speaking-and-quiet) and [Assistant output](../../../MobileHarness/Agents/Assistant/Output/README.md).

The Assistant uses the configured Decision service for interruption and waking. A rejected or failed wake judgment preserves quiet mode. The [listening dialog repository](../../../MobileHarness/Storage/Database/ListeningDialogs/README.md) records judgments by session and episode. The original enum and trigger design remains in [ADR 0221](../../adr/0221-listening-mode-state.md).

## Remaining acceptance

| Area | Requirement |
| --- | --- |
| Default duplex preference | Evaluate a persistent user preference for the default duplex route. Quiet mode remains a per-conversation choice. |
| Do Not Disturb integration | Define an external source and whether it can prevent wake evaluation from enabling speech. |
| Decision accuracy | Evaluate entry and exit on real ASR text. The [historical evaluation](../../validation/Quiet-Exit-Evaluation.md) and [revised prompt evaluation](../../validation/Quiet-Exit-Decision-2026-11-25.md) cover existing exit cases. |
| Acoustic name wake | Verify correct generation and identity matching for the configured name on the normal device path. |
| Device and model acceptance | Verify echo cancellation, interruption, half-duplex admission, false and missed wakes, and latency on system and downloaded models. |

## Verification

Keep model quality evaluations in experiments and report native device and model acceptance separately. [Validation history](../../validation/Validation-History.md) records prior Swift tests and approvals by scope. Regression coverage should include Action argument rejection, model-origin entry and settlement, native wake, the cleared wake condition, and bounded persistence of quiet decisions.

The Speech tree and listening interface changes passed nine focused regressions, the 223-test isolated native runtime phase and all five iOS simulator builds. The full check exited with 32 issues across 17 integration tests in the parallel phase. After correcting stale playback channel and address expectations, all 17 passed on serial rerun alongside three listening regressions. The 22 offline repository checks also passed. Physical-device acceptance and real-model experiments were not run.
