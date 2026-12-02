# Single-image vision inference

Vision defines single-frame pose, face and hand requests. Provider adapters map their image and tensor coordinates back to the upright input image.

## Ownership and boundaries

Core owns ImageFrame/native buffers. PoseCapability owns inference contract; YOLO owns its image execution, preprocessing and decoding. Consumers own camera I/O, frame cadence, pose interpretation and motion decisions.

## External relationships and data flow

The diagram shows runtime calls and data flow, not compilation dependencies.

```mermaid
flowchart LR
 Caller --> Request[PoseRequest and ImageFrame]
 Request --> Capability[PoseCapability]
 Capability --> Adapter[YOLOPose]
 Adapter --> Result[Person boxes and COCO-17 joints]
 Result --> Caller
```

## Coordinate and lifetime contract

Input is unmirrored upright geometry in RGB or retained native BGRA with orientation. Result boxes/joints use original upright pixel dimensions, top-left origin, retained low-confidence scores and InferenceContext. Confidence is a model score, not identity or calibrated certainty. One image per call; no video frame queue exists.

Shared manager supplies .pose under one operation lease. Native scaleFit/end-to-end candidates are filtered/restored by the adapter without second NMS. Consumers independently choose presentation/semantic policies.

## Face and hand detection

`ModelVisionProviding.face` and `hand` expose optional single-image detection ports. Both consume `VisionImageRequest` and return the request context with typed detections in upright, unmirrored, top-left pixel coordinates. The providers reuse RGB and oriented BGRA sampling, then own their tensor transforms and decoding. Inference acquires one managed lease and loads the selected resource on demand. The existing pose lifecycle continues to use the pose resource.

[RetinaFace](RetinaFace/README.md) · [MediaPipe Hand](MediaPipeHand/README.md)

## Related design

[Parent design](../README.md) · [YOLO](YOLO/README.md)
