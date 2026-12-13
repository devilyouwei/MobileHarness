# Node event verification on 2026-12-13

The [implementation plan](../completed/Node-Events.md) covers the native event surface. Tests ran with Swift 6.4.2 and the full Xcode developer toolchain on the working tree following 133377de.

## Engineering tests

Six focused Swift tests passed. The three nodeEvents tests cover macro binding, dynamic dispatch, listener isolation, capacities, cancellation and host shutdown. The SpeechPlaybackTests fixtures exercise production order and overflow. VoiceTests compares the native recognition revision and identity with the final peer observation using synthetic audio.

The initial resource ownership test rejected the shared Speech catalog. After separating both catalogs, all 27 script regressions, boundary checks, formatting and plist checks passed. The final scripts/check.sh exit was 1. The 1,310-test integration run had one issue at ChannelSchedulerTests.swift line 1618. In randomizedTreeSchedulesSettleAndKeepTheirOrdering, seed 38 exceeded 60 seconds. An isolated, nonparallel rerun of all 64 seeds using swift test --skip-build reproduced the same timeout. This case also appears in the [earlier validation](Listening-Stop-Interruption.md). No scheduler implementation or time limit changed. All 223 live runtime tests passed.

## Builds and acceptance

The initial iOS compilation caught an incorrect scope in CapabilityModules. After correction, an in-progress build had stale resource inputs during the catalog move. The final scripts/build-ios.sh passed all five simulator schemes and verified 56 localized Action tables. Research-tool regressions, real-model experiments, native UI acceptance and physical-device audio were not run.
