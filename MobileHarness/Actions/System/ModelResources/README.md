# Model resource operations

The resource client projects ModelKit inventory into settings and routes configuration, download, cancel and removal through the installed resource manager. Storage settings hold the download source, model selections and speech preferences. ModelKit owns artifact files, transfers and installation receipts.

A settings update compares the confirmed selections, thresholds and voice against the proposed values. The maintenance port fences affected roles during the write. Resource removal quiesces affected work before deleting files. A download acknowledgment allows the UI to track progress. It leaves model selection unchanged.

Speech settings bind models by capability and validate installed artifacts. Keyword confidence and VAD thresholds use stepped values. Optional endpoint confirmation and speech enhancement have their own enablement flags. Restoring preferences reconciles selections against the available artifacts.

The Vision inventory includes optional RetinaFace and MediaPipe Hand rows. Their downloads use the saved Hugging Face endpoint. Installed Vision group readiness still depends on YOLO Pose.

## Execution ownership and lifecycle

ModelResourcesClient and ModelResourceInteractionWorkflow are Actions-owned UI facades. The root closes admission, cancels/joins restoration, autosave and up to 32 admitted UI operation workers. Coalesced source restoration has at most 32 waiters and explicit shutdown. ApplicationControl consumes typed intent and authorizes functions; actual preference/artifact services remain Actions-owned.

Resource preferences also persist vadOnsetWindows (1…16) and vadThreshold (0.05…0.95 in 0.05 increments). Missing fields decode as 8/0.65; validation rejects invalid ranges and steps. Speech detection edits restore the confirmed source before saving so unfinished domain edits are excluded. A read-only composition port supplies saved settings to perception; persistence errors propagate.

## Speech enhancement preference

`useSpeechEnhancement` is independent of the custom-ASR switch and defaults false when absent in stored records. Enabling requires an installed `deepfilternet3` artifact; restore disables and persists it after removal. The workflow preserves confirmed state on failed saves and does not save unfinished endpoint edits when toggling denoising. Existing bounded resource commands handle download/progress/cancel/delete; removal quiesces the voice owner before artifact deletion. The read-only enablement closure crosses App composition into Agents; Actions never processes PCM.
