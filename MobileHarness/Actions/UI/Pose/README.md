# Pose and gaze presentation

GazeActions and PoseActions send independent presentation updates. The receiving endpoint checks frame identity, session and sequence. Camera preview can continue when pose inference fails.

PoseOverlay encodes each joint as three integers. Coordinates use ten-thousandths of the image dimensions and confidence uses thousandths. The action validates rotation, timestamp, payload size and the 17 joints per detected person. An empty people array clears the overlay. Timing statistics describe inference and queueing before the renderer receives the result.

[PoseActions.showPose](PoseActions.swift) accepts at most 3,000 UTF-8 bytes and six people. Rotation must be a quarter-turn index from 0 to 3. Each coordinate must be within −10,000 to 20,000 and each confidence within 0 to 1,000. A malformed joint or invalid timing statistic rejects the entire update before presentation.
