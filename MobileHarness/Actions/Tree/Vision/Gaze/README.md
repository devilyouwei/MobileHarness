# Live gaze

VisionGazeNode exposes status (tracking) and target (x, y). Each accepted [pose](../Pose/README.md) updates the tracker once. The latest changed event carries the Pose session ID, frame sequence and target. An ordered lost event identifies the session on a tracking-to-untracked transition. Session teardown clears State. Avatar presentation belongs to the authorized consumer.

FaceGazeTracker requires two confident nose/eye points, prefers large reliable central faces and maintains a nearest spatial lock. Brief occlusion holds; recenter begins at 350 ms and lock releases at 550 ms. Deadband/adaptive smoothing and 20% gain produce x/y in [−1,1]. Crossing faces can exchange association; no identity model exists. No new result means no timeout-driven display change; camera cleanup resets gaze/overlay.
