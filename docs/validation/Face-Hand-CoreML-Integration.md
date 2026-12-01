# Face and hand Core ML integration

## Artifact evidence

The first-phase configuration uses the following public releases. Release archive contents match the pinned Hub tree's file sizes and object IDs. The publisher's directory SHA-256 values match the extracted RetinaFace package, both hand packages and the combined hand bundle.

| Artifact | Hugging Face revision | Installed bytes |
| --- | --- | ---: |
| RetinaFace | `f527f3066a92b04ca55eb3622c8ccfbd2fd6965b` | 944,253 |
| MediaPipe Hand | `ddf3c3a6a6f832fde2fff50910c8383beed2c0a0` | 15,340,874 |

[RetinaFace model card](https://huggingface.co/hugging-mac/retinaface-coreml) · [MediaPipe Hand model card](https://huggingface.co/hugging-mac/mediapipe-hand-coreml)

RetinaFace's publisher identifies the converted release as MIT. The MediaPipe Hand publisher labels its conversion `mediapipe-pytorch-license` and points to the Qualcomm distribution terms and the linked MediaPipePyTorch implementation license. The App catalog downloads the public conversion and records the publisher's label.

## Verification procedure

[FaceHandTests.swift](../../Tests/ModelKit/Vision/FaceHandTests.swift) uses the production ModelKit installer and independent default detection ports. The optional download test takes a public [scikit-image face image](https://raw.githubusercontent.com/scikit-image/scikit-image/v0.24.0/skimage/data/astronaut.png) and [MediaPipe hand image](https://storage.googleapis.com/mediapipe-assets/right_hands.jpg). The test creates an isolated installation, verifies positive and empty detections, and removes an installed model.

```sh
HARNESS_TEST_FACE_HAND_DOWNLOAD=1 \
HARNESS_TEST_FACE_IMAGE=/absolute/path/to/astronaut.png \
HARNESS_TEST_HAND_IMAGE=/absolute/path/to/right_hands.jpg \
swift test --filter downloadedFaceAndHandModelsRunSingleImages
```

The standalone engineering cases cover catalog membership, missing resources without affecting the pose port, and clockwise BGRA sampling. The existing YOLO suite covers pose behavior independently.

## Verification on 2026-12-02

- Artifact integrity passed for every pinned package member and each publisher directory digest.
- The iOS Core ML compiler accepted the three packages using `--platform ios --deployment-target 18.0`. iPhone execution and manual Vision settings acceptance are separate.
- The initial macOS integration run completed both installations and reached RetinaFace prediction. It exposed the generic backend's previous 1,048,576-element input ceiling. RetinaFace needs 1,228,800 elements. The backend now caps each input at 2,097,152 elements and keeps the existing output limit.
- The repository's `./scripts/check.sh` stops at a missing directory README in the existing `MobileHarness/Actions/Speech/Support` directory. The separate checker regression suite passed its eight Python tests. Focused Swift formatting, Xcode project syntax, and diff checks passed.
- The next integration run passed inference and exposed two hand issues on the published right-hand fixture. The adapter now shifts the crop toward the fingers in the rotated palm frame and maps the pinned graph’s mirrored handedness labels to unmirrored subject coordinates. [MediaPipe test fixture and expectations](https://github.com/google-ai-edge/mediapipe/blob/master/mediapipe/tasks/cc/vision/hand_landmarker/hand_landmarks_detector_graph_test.cc)
- The final real-model run passed on Apple silicon with macOS 27.2.1. The production installer published both resources, the face result returned five landmarks, and both the upright and inverted hands returned 21 landmarks with right-handed predictions. Both models returned empty detections for a blank frame. Removing RetinaFace left MediaPipe Hand available. All three tests in the focused run passed.
- `./scripts/build-ios.sh` passed all five Simulator schemes. The Simulator app also rebuilt with the final hand adapter, and the final hand adapter and Core ML graph passed direct iOS Simulator type checks.
- Targeted Swift regressions recorded 69 passing tests and three opt-in YOLO skips. Two additional Settings workflow tests passed, including the Vision list filter.
- Manual Vision settings UI and physical iPhone acceptance were not run. This was a single-image smoke test, with no research or performance matrix.

## Physical iPhone installation on 2026-12-02

The physical-device Debug scheme built and signed successfully from the current workspace. The packaged ModelKit catalog matched the source, including RetinaFace, MediaPipe Hand and YOLO Pose. The installation copy used build 2026120202, incremented from the prior installed build 2026120201, and passed strict verification with the existing development identity.

CoreDevice installed MobileHarness 0.1.0 (2026120202) in place on the paired iPhone 17 Pro. The installation receipt reported success with sequence 8576. A separate installed-app query returned the same version and build. Model execution and manual Settings acceptance on the iPhone remain unverified.
