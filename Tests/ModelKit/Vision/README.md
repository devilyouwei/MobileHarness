# YOLO pose tests

Purpose: validate pose transport, preprocessing, raw decoding and lifecycle. Design goals: deterministic geometry fixtures and explicit opt-in model execution.

RGB bounds, padding, end-to-end decoding without NMS, coordinate restoration, malformed tensor rejection, typed registration and missing artifacts.
Opt-in blank-image inference / unload / reload / shutdown via YOLO_POSE_MODEL_ROOT.

Native preprocessing tests cover RGB/BGRA channels, constant-color resampling, exact 114 padding, buffer reuse across aspect-ratio changes, malformed dimensions and source byte count. Tensor extraction tests cover Float16/Float32/Double and contiguous, padded and transposed storage, plus unsupported types. Overlapping output rows must remain distinct; old raw-head shape, invalid classes/scores and malformed coordinates are rejected.
`POSE_PERFORMANCE_CHECK=1 swift test --filter poseProcessingPerformance` compares warmed host medians (five iterations) with the pre-optimization letterbox/tensor reader retained only as test references. Old preprocessing timing covers RGB letterbox only; new timing includes the full RGB-to-model buffer step. No timing threshold is used.

Native tests cover dimensions/orientation, continuous scaleFit offsets and opt-in real Vision inference in four orientations. POSE_VISION_BENCH=1 plus YOLO_POSE_MODEL_ROOT enables an isolated warmed Vision vs vImage/direct and CPU+ANE vs all host baseline (five samples after three warmups). Square constant input excludes realistic resampling/accuracy claims; total includes tensor extraction, and is not sustained camera FPS.

Real-model tests and benchmarks load yolo26n-pose only. Tensor fixtures are [1,300,57] in contiguous, padded and transposed layouts.


## Face and hand tests

`FaceHandTests.swift` checks both catalog entries, missing-artifact separation from pose, and BGRA orientation. The opt-in integration test exercises the production Hub installer and the default ModelKit detection ports with one positive image per model and one blank image.

## 文件归属

- [CoreMLTensorTransferTests.swift](CoreMLTensorTransferTests.swift)
- [PoseTests.swift](PoseTests.swift)

## 契约覆盖

CoreMLTensorTransferTests validates the shared CoreML graph transfer with dense Float16/Float32/Double/Int32 tensors and padded strided storage, including padding preservation.
