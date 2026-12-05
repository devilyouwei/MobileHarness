# Visual follow target switching

The visual follow feature uses YOLO body pose. The Face display can estimate gaze direction from pose landmarks, and Photographer can use recent pose observations to drive device following. This requirement adds spoken target selection and switching during a follow session. [Current vision flow](../../MobileHarness/README.md#13-camera-preview-vision-and-tracking) · [Current Photographer flow](../../MobileHarness/Agents/Photographer/README.md)

## User scenarios

| Target | Voice examples | Follow input |
| --- | --- | --- |
| Hand | “跟随我的手”, “切换成跟手” | A visible hand region or hand landmarks |
| Face | “跟随我的脸”, “改成跟脸” | The location of a visible face |
| Person or full body | “跟随人”, “跟随我的全身” | Person boxes or body landmarks, compatible with current pose following |
| Animal | “跟随动物”, “跟随那只猫” | Categories supported by the selected model. A named species selects its matching category. Settings lists available categories. |

- An unspecified “开始跟随” uses the session's selected target and defaults to a person when none has been selected. The first “跟随我的手” can open visual follow and select hands in one request. “改成跟脸” can switch an active follow session using its healthy camera capture. Use the existing visual follow entry point to stop.
- The follow mode represents the requested target type. The lock state represents whether a visible instance has been acquired. When a switch succeeds and the frame has no match, report the selected type and that the feature is searching. Report the blocker and effective mode when the model is missing, the target is unsupported, camera permission is unavailable, or the switch fails.
- Photo and video recording use their own entry points. [Photographer composition and motion](Photographer-Proposal.md)

## Speech, actions and state

- Assistant uses its existing Agent and Skill calls for follow intent. Extend the ApplicationControl Vision instructions and bilingual examples. Map “人” and “全身” to the same target. Submit a clear intent as an Action and ask for clarification when the target is ambiguous.
- Add a typed camera perception Action with the proposed model alias `Vision.setFollowTarget`. Accept hand, face, person, and animal, with an optional supported category for animals. Use the existing Vision permission, execution and receipt path. Reject invalid arguments. The receipt distinguishes searching, locked, unavailable and failed, and reports the effective target. Repeated requests for the same target preserve healthy capture.
- Actions owns the active mode and switch transaction. Observations and failures use the protected ports and Gateway. Public state includes the effective target, mode and model availability or failure. Invalidate old observations and motion output during the switch. [Camera Actions](../../MobileHarness/Actions/Apps/Camera/README.md)

## ModelKit and Vision settings

- Keep the existing pose model and register capabilities for hands, faces, people and supported animal categories. One model may support several targets. Verify candidate models on device for recognition quality, latency and resource usage.
- The catalog exposes model identity, version, targets and supported categories alongside installation and readiness. Observations carry the target type, confidence, position or landmarks, frame identity and association ID when the model supplies one. ModelKit owns model-specific coordinate conversion. Business code owns target locks and action policy. [Vision model registration](../../MobileHarness/ModelKit/Support/Management/VisionDefaults.swift)
- Vision settings groups compatible models by target and shows selection and resource state. One model can appear for several targets. Existing body pose configurations remain valid. When no matching model is ready, report the missing capability and let the user open Settings to install or select it. [Vision settings](../../MobileHarness/UI/Settings/ModelResourcesView.swift) · [Navigation boundaries](Manual-Navigation-and-Agent-Interaction.md)

### Phase 1 model integration

- Add RetinaFace and MediaPipe Hand from pinned Hugging Mac Core ML releases. Use independent catalog entries and install roots. The two MediaPipe packages are one installation. Reuse the Hugging Face downloader and add both resources to Settings → AI Models → Vision. YOLO Pose remains the required artifact for existing visual readiness.
- Define the single-image contracts under `ModelKit/Vision` and place provider implementations in sibling `RetinaFace` and `MediaPipeHand` directories. Register typed capabilities through ModelKit Management and expose inference through the Vision port. Each request uses one managed resource lease, including both stages of hand inference. Shift the landmark crop toward the fingers in palm-local coordinates so upside-down hands use the same crop geometry as upright hands. Normalize the pinned hand model’s handedness labels to the subject’s left and right for unmirrored input. Keep request identity and upright image coordinates. Surface missing artifacts and execution failures. The shared Core ML graph must accept RetinaFace's 1,228,800-element RGB input while retaining bounded tensor validation.
- Update the owning ModelKit, Vision, provider, catalog and Settings READMEs. Document the additional resources in the application architecture and user guide. Camera routing and follow behavior belong to the later phase.
- Verify that each resource downloads, loads and produces real single-image detections. Cover positive and empty outputs, landmarks, orientation, installation integrity, and existing YOLO readiness. Record engineering, build, model execution and iOS acceptance separately.

## Follow behavior and acceptance

- VisionPerception consumes frames according to the mode and publishes fresh observations. Keep one inference in flight and overwrite pending input with the latest frame. Filter by effective target and lock one candidate under explicit association rules. A short occlusion can recover only when association is reliable. Loss, expiry or ambiguity withdraws control output while the feature searches or waits for a new selection.
- Face gaze and authorized device following use the same effective target. Mode and lens switches, stop, backgrounding, permission revocation, and device disconnect clear stale targets. Late frames and commands cannot restore old output. Reuse device authorization, resource leases, motion limits and manual takeover. Record both perception lock and actual device response. [VisionPerception](../../MobileHarness/Agents/VisionPerception/README.md) · [Photographer](../../MobileHarness/Agents/Photographer/README.md)
- Engineering acceptance covers all four voice intents and synonyms through Action completion, legacy pose configuration, failure receipts, switch races, target loss, late results, missing models and camera reuse. Device acceptance covers Settings, real recognition and following for each target, switching, stop and takeover. Record time to lock, time to withdraw output after target loss, and false follow events. Separate software and physical-device evidence.
