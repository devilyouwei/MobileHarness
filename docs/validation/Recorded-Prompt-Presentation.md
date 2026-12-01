# Recorded prompt presentation validation

See the [implementation plan](../requirements/technical/Recorded-Prompt-Presentation.md).

## Engineering checks

Eleven focused Swift cases passed. Tests verify that detail reads preserve multiple transport attempts, capture state and original request bytes. They also verify message roles and ordering, tool call pairing, per-message image references, and reading the exact image bytes through both the presentation parser and the SQLite history workflow. The clear-log tests confirm that business history survives, all agents' request logs can be cleared, and delayed writes do not recreate deleted records.

`./scripts/check.sh` passed the initial source and module-boundary stage and stopped at the existing production model catalog assertion before running the Swift phases. Changed Swift files passed format lint and the diff passed whitespace checks.

## Simulator builds

`./scripts/build-ios.sh` passed for all five simulator schemes: `MobileHarnessSimulator`, `ModelKitRuntime`, `ModelKitNemotron`, `ModelKitSilero`, and `ModelKitAppleLLM`. The build script also verified the packaged Agent resources, Live Activity, and English and Simplified Chinese localizations.

## Native acceptance

The signed iPhoneOS build of Mobile Harness 0.1.0 (2026120110) passed strict signature and packaged-resource checks. It was installed in place on the iPhone 17 Pro, and a separate device query confirmed the installed build number. The installation did not include an uninstall, a data reset, or an app launch.

Physical-device UI verification and real-model experiments remain pending. A device check can open a request detail with two captured attempts and multiple image-bearing messages, expand each attempt and its message rows, and confirm that clearing the log removes all prompt details. Research-tool regressions were not run.
