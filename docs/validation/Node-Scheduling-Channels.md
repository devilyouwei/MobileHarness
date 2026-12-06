# Node scheduling and camera recording validation

On December 5, 2026, the macOS Swift tests exercised the Actions scheduler, the camera recording session with simulated native camera callbacks, and the Agent recording workflow. The [requirement](../requirements/technical/Node-Scheduling-Channels.md) defines the contract.

- Eleven focused tests passed. The tests cover root and nested node paths, the shared Camera node, independent work across nodes, scoped completion, recording startup and explicit stop, audio handback and startup failure.
- The recording-session test checks that a photo request encounters the resourceBusy failure after startup and regains access after stop while the pending clip is still available to save.
- The Agent integration test checks that the Assistant receives the start receipt and continues before VisionPerception requests stop with the same recording ID. The countdown test uses an injected monotonic clock to verify the three-second schedule and cancellation cleanup.
- The iOS simulator build script succeeded. Physical camera, microphone, shutter timing, real-model experiments and research-tool regressions were not exercised.

The standard engineering check exited with status 1. The 1,283-test integration run reported 14 issues across five tests covering speech recognition recovery, wake acknowledgement, interruption, conversation persistence and specialist pause. All five passed in a separate nine-test serial run, including the camera countdown and scheduler cancellation cases. The 233-test isolated runtime phase passed. Source boundary checks, 22 script regression tests, Swift formatting and plist validation passed.

## Channel Tree validation, December 6, 2026

The final serial scheduler run passed all 44 selected tests, including cross-source prefix barriers, ordinary parent overlap, nested starts, deferred ends, transit cancellation, capacity diagnostics, direct Tools and admission observations. The five iOS simulator schemes and packaged resource verification passed in an isolated checkout based on 11c420f9 with the Channel Tree changes. The shared working copy encountered compilation errors in the concurrent Editor migration.

The full engineering run did not pass as a whole. Boundary checks, 23 Python regressions, Swift formatting and plist validation passed. The first integration run exposed a capacity diagnostic mismatch when the parent and destination were both full. The scheduler now reports the destination in that case, and the existing regression passed. On the final serial replay, 50 of 51 integration tests passed. The remaining Agent context fixture explicitly loads Example.View and expects unloading Example to remove the child selection. The isolated checkout retains this earlier fixture. It bypasses the scheduler. The native camera Metal presentation check also reported a timeout in the full run. Its standalone invocation exited successfully but did not emit a test-completion record. The isolated 223-test live runtime suite passed. No real-model experiments, research-tool regressions or physical-device acceptance were run.
