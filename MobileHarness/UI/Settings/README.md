# Settings, records and device views

The Settings SDK supplies typed request sources, presentation state and form controllers. The [Settings App](../../Actions/Tree/Settings/README.md) composes the provider, model and Bluetooth screens. [Album](../../Actions/Tree/Album/README.md) supplies its menu entry and page. [History](../../Actions/Tree/History/README.md) registers the record destinations. Each feature owns its editable draft and presentation state. Injected controllers perform queries and mutations and return the confirmed values.

ModelResourceInteractionWorkflow applies returned inventory at the requesting refresh generation and renders preference or download failures. A foreground artifact change triggers the same inventory request. Superseded results leave the current page state intact. ProviderSettingsClient stages private data through the settings request source. SettingsFormController merges a page's edits into the last confirmed configuration. Discovery results are keyed by provider and fenced by request identity. Assistant, Writer and Decision save their own selections. WelcomeProviderView uses the same provider form transaction. ModelResourcesView presents installation progress and validates changes against the supplied choices.

BluetoothSettingsView receives connection snapshots and scan results from ApplicationControl. Its cancellable view task owns the scan button, loading state and scan error. The native System Settings link and connected-device detail route respond to manual taps. BluetoothInteractionWorkflow queues manual operations and fences stale motion commands. The settings album owns its navigation and selection. The Album App owns the Home window browser and reads media through the [UI Album interface](../Album/README.md).

<a id="writer-记录与作品"></a>

## Writer records and workspaces

The [History presentations](../../Actions/Tree/History/Presentation/README.md) render Assistant and Writer records through separate query ports. HistoryTask and WriterEditBlock share HistoryTaskStatus. Their conversation timeline is an ordered list of original requests. HistoryConversation merges task observations by ID. ConversationHistoryPresentation builds rows off the main actor from the loaded request order and explicit task boundaries. Highlighting follows the task across execution sessions. A terminal change without a closing call uses the last request in the conversation before settlement, after a later request or the final page confirms the boundary. WriterEditBlock supplies display identity, requirements, timing and outcome within a workspace message list. WriterEditCursor pages by settlement time and task key. WriterInboxItem and WriterInboxCursor page received messages independently. Their optional execution link opens the corresponding management previews. Each expanded block pages forward independently by request position. [WriterRecordContracts](WriterRecordContracts.swift) supplies the typed Writer values and paging contracts.

The App Language picker edits an injected preference binding independently of provider drafts or model settings. The selected locale refreshes the current view hierarchy. Resource labels and built-in status messages use the shared UI String Catalog, and provider names, model identifiers and stored history remain source data.

In Vision settings, RetinaFace and MediaPipe Hand have independent download and removal rows alongside YOLO Pose. The two MediaPipe components share a single row. The Actions host supplies status and applies the saved Hugging Face source to the new resources.

The [history workflow](ConversationHistoryWorkflow.swift) requests a metadata snapshot through ApplicationControl, renders its checkpoint status, and refreshes after each manual mutation. Automatic title completion signals the visible list to request fresh data. Detail reads and paging use the same typed request source.

## Direct container contract

UI-owned typed request/reply capabilities have one consumer and at most 64 outstanding requests, including accepted work. Acceptance does not complete a request. Cancellation, consumer exit, root invalidation and late replies are generation-fenced. Foundation dependencies remain empty. Current cross-module ownership is defined by the [overall design](../../README.md).

## Agent-owned UI inputs

Settings, resource, device and history subcontainers own their typed request/reply sources and UI generations. Business consumers are constructor-injected owners outside UI; pages and local interaction facades submit through these sources. UI contains no business event subscriber or Gateway dependency. Actual query/effect failure remains a failed receipt, with late completion fenced by generation.

Implemented: Provider URL input is optional. Blank/whitespace input resolves to https://api.openai.com/v1 on modal confirmation, sharing the same URL identity as an explicit official endpoint. Keep name/key, duplicate checks, and nonempty HTTP/HTTPS validation. Cover default resolution and duplicate default providers.

## Execution ownership and lifecycle

SettingsFormController retains up to 32 active/cancelled discovery workers. Overflow reports an explicit UI error. Cancellation advances revision immediately, while shutdown closes new work and cancels/joins every retained worker. Actions invokes this UI-owned cleanup through its injected facade; UI imports no business module.

## Passive state observation

Native destination buttons, pickers, toggles and provider fields use local SwiftUI bindings. Only the user's confirm or save operation submits the form's business request.

The owning stateSnapshot entry point reads current local business/capability values and runtime admission/work facts in the owner's isolation domain. It performs no action, acquisition or device activation. The module root composes the explicitly selected fields; unknown diagnostic coverage is not healthy evidence. Domain-specific completion and failure contracts above remain authoritative.

Album State includes content and operation alongside list facts. Device recovery machinery is Runtime; visible connection/scanning are Business.

Settings Business.enabled is the editable cloud switch, loading is provider/model discovery, and saving is a settings write. Resource itemCount counts presented catalog entries; saving is source/custom-speech preference persistence, not download activity. These meanings are included in descriptors. Form operation failures are typed Business problems and album load failure is Business.content=failed; UI engineering health remains unknown without actual presentation-health evidence.

The State operation attribute belongs to ui.album. ui.navigation reflects navigation-owned facts only; its State projection does not include the album operation. Existing typed UI context composition remains a page-rendering interface.

## Album video presentation

Album items carry MIME; video/quicktime shows a play badge and opens a local-file player using AlbumInput.video → AlbumReply.video(URL). Thumbnail requests remain image Data and are decoded by the existing thumbnail renderer. Export/delete share existing typed requests and busy/admission behavior, with media-aware labels. Leaving detail clears the URL/player. The photo picker still imports static photos only; video capture comes from Camera.

Swiping to delete a provider opens a native confirmation. Cancel preserves the draft. The save button stays busy until the receipt returns. The settings page submits save confirmations, save failures and restore errors to the root notice owner. Its single bottom Toast and expiry survive navigation. Model discovery failures retain their per-provider retry controls.

## Wake word

[WakeNameSettings.swift](../../Actions/Tree/Settings/Models/WakeNameSettings.swift) opens with an editable name and separate interruption and wake switches. The microphone button starts a continuous three-take run. Its fixed-size circle contains the startup spinner and then the red stop control. The status area reserves space for the tallest localized label at the current width and text size. The take count stays directly below it through completion. Confirmed speech or an onset candidate activates a level-responsive halo with reduced-motion support. The progress ring distinguishes pending from accepted takes and rolls a rejected arc back. Each accepted transcription updates the editable name. Three accepted samples stop the microphone and show a checkmark. The checkmark resets the draft to idle. An existing profile opens without acquiring audio. Reset wake word reveals the idle control. Only Save commits changes.

## Speech models

The Speech page starts with sound source localization. Users can start or end capture while watching the direction update. The remaining sections configure voice activity detection, end-of-turn confirmation, noise suppression, keyword spotting, ASR and TTS. An explanation below each VAD slider describes the effect of changing the onset window count (1–16, default 8) or speech probability threshold (0.05–0.95, default 0.65). Keyword spotting provides separate editors for the acoustic wake word and the bilingual interruption list. The latter includes a continuous test using the selected model. The downloads area groups installation, progress, cancellation and removal by capability.

The wake-word sheet edits the reply text alongside the name and switches. Saving generates the audio when needed, and a legacy profile can save without recording again.

The wake-word sheet persists its quiet timeout independently of the name draft. The menu applies immediately, including before enrollment. The default is 60 seconds.
