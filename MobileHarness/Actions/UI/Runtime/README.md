# Runtime presentation

RuntimePresentation sends island content, Bluetooth status and measured microphone spectrum to their presentation owners. Each path uses the session or generation associated with the update.

RuntimePresentation executes validated display requests. Agent-owned internal Tools reach the registered handler through the producer's Gateway consumer. ApplicationControl supplies classified failures and Bluetooth facts. Each Agent owns its Island content and lifecycle. showHome and showSettings complete after presentation or propagate its failure.

| File | Responsibility |
| --- | --- |
| [BluetoothStatusActions.swift](BluetoothStatusActions.swift) | Decode Bluetooth status and apply it through the injected presenter. |
| [MicrophoneSpectrumPresentation.swift](MicrophoneSpectrumPresentation.swift) | Validate and smooth spectra and fence capture handles and UI generations. |
| [IslandActions.swift](IslandActions.swift) | Declare calls, parse commands, bind the module and validate callers and images. |
| [RuntimePresentationCapabilities.swift](RuntimePresentationCapabilities.swift) | Declare connection and runtime presentation ports. |
| [RuntimePresentation.swift](RuntimePresentation.swift) | Bind root and session presenters. Deliver model-request eyes directly to the expression presenter. |

The request indicator validates the root session and the producer's sequence within its incarnation. It accepts a matching request end even after capture or playback has stopped. Local model loading has a separate revision. Caption setup goes to the session presenter.

## Island execution

IslandModule binds present, end and setPresentation. present creates an activity or updates it by revision. IslandCommand validates fields before IslandPresentationService submits to UI. Source and session come from the trusted invocation. An activity owner controls its own activity.

setPresentation accepts compact or expanded. Expanded requires detail. The component owns size and animation. Receipts distinguish submission, local completion and system submission. Local presentation can succeed when the system disables Live Activities.

IslandContent carries primary and secondary metrics and optional text and thumbnail detail. Local expanded detail can be selected separately from live status. Activities with detail may expand automatically. Speech, camera and connection facts can omit detail. Setting liveActivity to false disables system projection. Elapsed start times use Swift Codable Date, with 2001-01-01 UTC as the epoch. UI renders elapsed time locally.

IslandThumbnailPresenting registers and releases image references for the submitting owner. The Action cannot read arbitrary files or URLs. Roles join cleanup and retries before retiring producer permissions. The runtime service has no cross-role observers, Bluetooth expiry policy or role-phase mapping. See [Island publication](../../../Agents/Support/README.md#shared-island-transport).

## Lifecycle and spectra

UI owns foreground animation, mounting, manual collapse and serialized ActivityKit submission. The root owns activity and endpoint lifetime. Microphone spectra use UUID capture handles. Playback spectra use a dedicated data port. Neither stream submits a per-frame Island Tool. The caller handles submission failures. See [runtime logs](../../../UI/Components/RuntimeLog/README.md) and [UI domain](../README.md).
