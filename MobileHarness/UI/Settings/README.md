# Settings, records and device views

Settings composes provider forms, role model selectors, speech resources, device controls, history and album views. Each feature owns its editable draft and presentation state. Injected controllers perform queries and mutations and return the confirmed values.

ModelResourceInteractionWorkflow applies returned inventory at the requesting refresh generation and renders preference or download failures. A foreground artifact change triggers the same inventory request. Superseded results leave the current page state intact. ProviderSettingsClient stages private data through the settings request source. SettingsFormController merges a page's edits into the last confirmed configuration. Discovery results are keyed by provider and fenced by request identity. Assistant, Writer and Decision save their own selections. WelcomeProviderView uses the same provider form transaction. ModelResourcesView presents installation progress and validates changes against the supplied choices.

BluetoothSettingsView receives connection snapshots and scan results from ApplicationControl. Its cancellable view task owns the scan button, loading state and scan error. The native System Settings link and connected-device detail route respond to manual taps. BluetoothInteractionWorkflow queues manual operations and fences stale motion commands. The settings album owns its navigation and selection. The Home window uses the [album browser](../Album/README.md) retained by UIAlbumContainer.

<a id="writer-记录与作品"></a>

## Writer records and workspaces

Assistant and Writer records use separate query ports. Lists retain loaded pages across detail navigation and use the supplied continuation cursor. The selected request supplies the displayed prompt, ordered images, sampled Actions State paths and its function catalog. Clearing diagnostic logs preserves business text and results. Writer details also expose workspace files through the preview and export port. A workspace's message list splits consecutive messages of one delegation into a section titled by that delegation's original text, so each run of edits shows the request that caused it. A delegation's detail lists every workspace it worked in. The Workspace entry section shows requests from the entry layer, including later returns to that layer.

The App Language picker edits an injected preference binding independently of provider drafts or model settings. The selected locale refreshes the current view hierarchy. Resource labels and built-in status messages use the shared UI String Catalog, and provider names, model identifiers and stored history remain source data.

In Vision settings, RetinaFace and MediaPipe Hand have independent download and removal rows alongside YOLO Pose. The two MediaPipe components share a single row. The Actions host supplies status and applies the saved Hugging Face source to the new resources.

The [history workflow](ConversationHistoryWorkflow.swift) requests a metadata snapshot through ApplicationControl, renders its checkpoint status, and refreshes after each manual mutation. Automatic title completion signals the visible list to request fresh data. Detail reads and paging use the same typed request source.

Settings routes directly to injected Assistant chat records and Writer workspace records through assistantHistory/writerHistory. Original model requests remain the source of request rows. Assistant detail shows the selected request’s recorded ReACT action results above its user input. Each section appears only when it has content. Timeline rows use the action result body as the title when present and truncate it at the tail after two lines. Legacy continuation input contributes only its identifiable action results. Assistant detail shows the retained response and structured interruption evidence separately. Prompts list the recorded attempts for the selected request. Each attempt shows its capture format and state and renders ordered message roles, recorded tool definitions and calls. User-role images appear under their recorded messages and in the upper User Request section, even on continuations without new user text. Thumbnails open the full image from the selected request log.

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

My Writer refreshes its activity panel and loaded workspace pages every two seconds while visible. The panel lists all open titles and the current assignment phase. A green waveform and label indicate active work, a blue folder and label indicate an open session, and a purple pencil alone identifies a closed workspace. VoiceOver announces each state. Previous error and cancellation labels wrap beside the title independently. The panel and rows share a snapshot. A failed snapshot shows unavailable status until a refresh succeeds. Rows show workspace ID, cumulative request count and content modification time, newest first. HistoryStateFlowLayout wraps titles, markers and open names.

Assistant uses HistoryRecordRow with a blue icon and shows Current Conversation, Past Conversations and New Conversation. Assistant metadata shows actual turnCount (falling back to loaded turns only when absent) and createdAt. Metadata and dates share a line where space permits and stack at narrow widths/large text sizes without dropping fields. HistoryListPresentation formats dates in the supplied/current calendar and time zone as MM/dd HH:mm or yyyy/MM/dd HH:mm across years. Workspace header combines a vertically centered purple icon with a text column: small secondary monospaced workspace ID above the full wrapping title. Start time, update time, total rounds and file browsing follow in that order. Workspace conversation export is an icon button in the top-right toolbar, retaining the existing share and failure flow. Request-row number badges use smaller subheadline digits and remain gray, red only for failed requests; titles, retries, timestamps and state capsules remain unchanged. WriterArtifactsControlling owns snapshot reads, native previews and source/ZIP/PDF export.

Swiping to delete a provider opens a native confirmation. Cancel preserves the draft. The save button stays busy until the receipt returns. The settings page submits save confirmations, save failures and restore errors to the root notice owner. Its single bottom Toast and expiry survive navigation. Model discovery failures retain their per-provider retry controls.

Writer's debug log keeps Prompts and generation metrics collapsed initially. Writer and Assistant use the same recorded-attempt view for application snapshots, Chat Completions, and Responses. Generation metrics use the recorded model, settings, timing, finish reason, usage and failure evidence when available.

Writer workspace records represent agent-owned workspaces; runtime delegation states are not task-level presentation fields. Delegation groups use local display ordinals, never UUID text. Internal delegateID remains available only in full evidence/export, while window/file controls use readable workspace_N and window_N references.

## Wake word

[WakeNameSettings.swift](WakeNameSettings.swift) opens with an editable name and separate interruption and wake switches. The microphone button starts a continuous three-take run. Its fixed-size circle contains the startup spinner and then the red stop control. The status area reserves space for the tallest localized label at the current width and text size. The take count stays directly below it through completion. Confirmed speech or an onset candidate activates a level-responsive halo with reduced-motion support. The progress ring distinguishes pending from accepted takes and rolls a rejected arc back. Each accepted transcription updates the editable name. Three accepted samples stop the microphone and show a checkmark. The checkmark resets the draft to idle. An existing profile opens without acquiring audio. Reset wake word reveals the idle control. Only Save commits changes.

## Speech models

The Speech page starts with sound source localization. Users can start or end capture while watching the direction update. The remaining sections configure voice activity detection, end-of-turn confirmation, noise suppression, keyword spotting, ASR and TTS. An explanation below each VAD slider describes the effect of changing the onset window count (1–16, default 8) or speech probability threshold (0.05–0.95, default 0.65). Keyword spotting provides separate editors for the acoustic wake word and the bilingual interruption list. The latter includes a continuous test using the selected model. The downloads area groups installation, progress, cancellation and removal by capability.

The wake-word sheet edits the reply text alongside the name and switches. Saving generates the audio when needed, and a legacy profile can save without recording again.

The wake-word sheet persists its quiet timeout independently of the name draft. The menu applies immediately, including before enrollment. The default is 60 seconds.
