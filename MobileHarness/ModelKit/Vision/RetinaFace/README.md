# RetinaFace adapter

RetinaFace letterboxes a frame for the face detector, decodes its output and maps surviving detections back into input-image coordinates.

[Development guide](../../AGENTS.md) · [Vision contracts](../README.md)

RetinaFace loads the pinned MobileNet0.25 Core ML package under one managed resource lease. It uses a 640 × 640 RGB letterbox, channel mean subtraction, and the reusable tensor backend. The decoder validates three output shapes, decodes 16,800 priors, applies score filtering and NMS, and restores boxes and five landmarks to the upright source image. It returns at most 16 faces.

The model takes RGB8 or oriented BGRA through the shared Vision sampler. Local compilation happens on first use. An absent package or failed load or prediction surfaces an error. The model card records the upstream MIT license and the artifact provenance. [Hugging Mac RetinaFace](https://huggingface.co/hugging-mac/retinaface-coreml)
