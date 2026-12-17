# Type-owned State verification

On 2026-12-18 the working tree based on `6fc656a5` exercised the [type-owned State contract](../completed/Type-Owned-State.md).

## Engineering checks

- The first phase of `./scripts/check.sh` passed the boundary checks, 29 script tests and strict formatting. Of 2,160 ordinary Swift tests, one initially failed. The anonymous snapshot test matched a static instruction mentioning the task path. The corrected assertion checks the State row, sampled values, reflection and manifest independently.
- The rebuilt IntegrationTests bundle passed all ten focused cases. These covered a class and actor, concurrent registration rejection, new objects reading prior values, stale credentials, foreign installations, sessions, anonymous reads and writes, shared Speech, revocation after stop, and the conversation task lifecycle with SQLite. Two internal Island calls ran through the output router with synthetic handlers. They carried neither a credential nor a Channel and the original conversation Channel was reused.
- A full rerun of `./scripts/check.sh` exited 0. All 2,160 ordinary Swift tests, 224 LiveRuntimeTests and project configuration checks passed. The native presentation output ended during the first Web test after ten individual camera and navigation passes. A standalone whole-suite attempt also ended early during Metal drawing despite a zero exit status. Running the four native Web cases separately produced four explicit passes. There is individual passing evidence for all 14 macOS presentation cases, with no single complete suite summary.
- `./scripts/build-ios.sh` passed all five simulator schemes and resource checks. The build used unsigned simulator targets.
- The Assistant offline research regressions passed 54 tests using `python3 -m unittest discover -s experiments/assistant -p "test_*.py"`.

## Acceptance limits

No real model, physical phone installation, live conversation or physical Island acceptance was run for this change.
