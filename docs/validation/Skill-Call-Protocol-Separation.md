# Skill call protocol separation

Validation on 2026-12-01 covers the v5 resource migration, role-specific model requests and the built simulator bundle. The [requirement](../requirements/technical/Skill-Call-Protocol-Separation.md) defines the acceptance cases.

## Resource migration

Compared the eight v5 manifests with their v4 versions at the branch base. All Skill IDs, revisions, dependencies, State paths, aliases, canonical functions and Action Channels matched. All 32 English and Simplified Chinese instruction and description files matched byte for byte. The built MobileHarnessSimulator app passed the repository resource verifier for all 108 Agent and Skill assets.

All five simulator schemes passed via `scripts/build-ios.sh`: MobileHarnessSimulator, ModelKitRuntime, ModelKitNemotron, ModelKitSilero and ModelKitAppleLLM. The Xcode navigation audit also required adding the missing project reference for the existing AgentSpeechSynthesis.swift source.

## Engineering and research checks

The resource and module boundary checks passed. The subsequent production model catalog check in `scripts/check.sh` stopped because its expected package set omits three packages present at the branch base: `kokoro-82m`, `smart-turn` and `zipformer-kws`. The eight Python engineering checker tests passed independently.

The focused Swift tests passed in three groups (57, 4 and 33 tests). Coverage includes the packaged schema, role isolation, Writer control and content requests, and OpenAI encoding and streaming.

The separate Swift run excluding realtime and native presentation suites recorded failures in five tests:

| Test | Observed failure |
| --- | --- |
| `assistantInstructionBudgetsKeepCatalogAndSafetyRules` | The expected transcription clarification wording was absent. |
| `controlGuideCoversEveryRegisteredControlEffect` | The guide headings did not match the expected control list and formatting. |
| `everyDeclaredActionIsGrantedOrComposedByCode` | The ungranted set also included the internal presentation function `UI.Island.setPresentation`. |
| `spokenStopUsesTheDecisionResult` | Four spoken-stop inputs produced different classifier usage and Signal outcomes from the test expectations. |
| `gatewayRequestRejectsCycleBeforeReenteringHandler` | The request expired before the test observed cycle rejection. |

An independent rerun passed the Gateway cycle case, Skill transition atomicity, Writer control/content separation, native continuation encoding and historical Tool result pairing. The isolated LiveRuntime suite passed all 233 tests. The native presentation run reported a failure in `cameraNativeMetalDrawStopAndLayerHandoff` while its window was inactive and did not produce a suite completion summary.

All 17 offline Assistant research-tool regressions passed. No real-model requests or physical-device runs were performed for this migration.
