# Live Vision

[Development guide](../../AGENTS.md)

VisionActionApp binds [Pose](Pose/README.md) and [Gaze](Gaze/README.md) under Vision. Each Node owns localized Resources. [Camera](../Camera/README.md) owns permissions, leases, capture generation, preview and lens changes. ActionsBusinessAssembly supplies the native camera observation port and pose capability. Starting Pose cannot open a camera.

VisionSession owns one independent capture task. It rejects concurrent sessions and binds one resident [consumer](../../../Agents/VisionPerception/README.md). The consumer prepares its authorized output scope and runs the session with paired results, output handling and a health monitor. VisionPipelineWorkflow joins all branches. An unexpected input ending reports a terminal diagnostic through the consumer before output closes. Output failure or cancellation cancels the reader even while the device is silent. Suspension joins work, resets both Nodes and permits a new generation. Permanent stop releases the consumer and closes admission.

Public Events carry values only. The private result pairs pose, gaze, encoded overlay and an opaque reference to the matching frame. Agents cannot unwrap that reference. Observation and State reads create no camera, model or per-subscriber inference work.
