# Node scheduling and camera recording validation

On December 5, 2026, the macOS Swift tests exercised the Actions scheduler, the camera recording session with simulated native camera callbacks, and the Agent recording workflow. The [requirement](../requirements/technical/Node-Scheduling-Channels.md) defines the contract.

- Eleven focused tests passed. The tests cover root and nested node paths, the shared Camera node, independent work across nodes, scoped completion, recording startup and explicit stop, audio handback and startup failure.
- The recording-session test checks that a photo request encounters the resourceBusy failure after startup and regains access after stop while the pending clip is still available to save.
- The Agent integration test checks that the Assistant receives the start receipt and continues before VisionPerception requests stop with the same recording ID. The countdown test uses an injected monotonic clock to verify the three-second schedule and cancellation cleanup.
- The iOS simulator build script succeeded. Physical camera, microphone, shutter timing, real-model experiments and research-tool regressions were not exercised.

The standard engineering check exited with status 1. The 1,283-test integration run reported 14 issues across five tests covering speech recognition recovery, wake acknowledgement, interruption, conversation persistence and specialist pause. All five passed in a separate nine-test serial run, including the camera countdown and scheduler cancellation cases. The 233-test isolated runtime phase passed. Source boundary checks, 22 script regression tests, Swift formatting and plist validation passed.
