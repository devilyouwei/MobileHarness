# MediaPipe Hand adapter

MediaPipeHand first detects palms and then crops each admitted region for its landmark model. Both graphs share a resource lease for the request.

[Development guide](../../AGENTS.md) · [Vision contracts](../README.md)

The adapter loads both Core ML packages under one resource lease. It letterboxes RGB input to 256 × 256, decodes 2,944 palm anchors, and uses weighted NMS to select up to four candidates. It shifts the rotated crop toward the fingers in palm-local coordinates and maps its 21 points back to upright source pixels. Bounds enclose the projected landmarks. The adapter maps the pinned graph’s mirrored handedness labels to the subject’s left and right for unmirrored input. Landmark depth is relative to the model crop.

An absent package, failed compilation, or malformed prediction surfaces an error. The installed resource includes both packages. The conversion carries the publisher's `mediapipe-pytorch-license` designation. [Hugging Mac MediaPipe Hand](https://huggingface.co/hugging-mac/mediapipe-hand-coreml)
